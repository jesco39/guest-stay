#!/bin/bash
# One-time, idempotent setup for GitHub Actions OIDC (Workload Identity Federation)
# deployment of guest-stay to the dunnage Compute Engine VM.
#
# Does NOT enable OS Login on the VM or project so existing metadata-based
# SSH keys used by manual deploy.sh scripts continue working.
#
# Prerequisites: gcloud CLI installed and authenticated with IAM/Compute admin rights.
# Usage: bash deploy/setup-oidc.sh

set -euo pipefail

PROJECT_ID="${GCP_PROJECT:-jesco39-com}"
VM_NAME="${VM_NAME:-dunnage}"
VM_ZONE="${VM_ZONE:-us-central1-a}"
POOL_ID="${WIF_POOL_ID:-github-actions}"
PROVIDER_ID="${WIF_PROVIDER_ID:-github}"
SA_NAME="${DEPLOY_SA_NAME:-guest-stay-deployer}"
ROLE_ID="${DEPLOY_ROLE_ID:-guestStayDeployer}"
INSTANCE_ROLE_ID="${DEPLOY_INSTANCE_ROLE_ID:-guestStayDeployerInstance}"
GITHUB_REPO="${GITHUB_REPO:-jesco39/guest-stay}"
GITHUB_OWNER="${GITHUB_REPO%%/*}"
DEPLOY_REF="${DEPLOY_REF:-refs/heads/main}"

PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
VM_SA_EMAIL="${VM_SERVICE_ACCOUNT:-${PROJECT_NUMBER}-compute@developer.gserviceaccount.com}"
CUSTOM_ROLE_FULL="projects/${PROJECT_ID}/roles/${ROLE_ID}"
INSTANCE_ROLE_FULL="projects/${PROJECT_ID}/roles/${INSTANCE_ROLE_ID}"
PROJECT_ROLE_PERMISSIONS="compute.projects.get,compute.zones.get,compute.zoneOperations.get"
INSTANCE_ROLE_PERMISSIONS="compute.instances.get,compute.instances.setMetadata"
ATTRIBUTE_MAPPING="google.subject=assertion.sub,attribute.actor=assertion.actor,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref,attribute.repo_ref=assertion.repository+':'+assertion.ref"
# Intentionally owner-scoped so the github-actions pool/provider can be reused by sibling
# jesco39/* repos (nhl-stats, cask, whisky). Impersonation of guest-stay-deployer itself is
# strictly restricted to jesco39/guest-stay:refs/heads/main via roles/iam.workloadIdentityUser.
ATTRIBUTE_CONDITION="assertion.repository_owner == '${GITHUB_OWNER}'"

echo "==> Project: ${PROJECT_ID} (${PROJECT_NUMBER})"

echo "==> Enabling required APIs..."
gcloud services enable \
    iam.googleapis.com \
    iamcredentials.googleapis.com \
    sts.googleapis.com \
    compute.googleapis.com \
    --project="$PROJECT_ID"

echo "==> Ensuring Workload Identity Pool '${POOL_ID}'..."
if gcloud iam workload-identity-pools describe "$POOL_ID" \
    --location=global --project="$PROJECT_ID" >/dev/null 2>&1; then
    echo "    Pool '${POOL_ID}' already exists."
else
    gcloud iam workload-identity-pools create "$POOL_ID" \
        --location=global \
        --project="$PROJECT_ID" \
        --display-name="GitHub Actions" \
        --description="Workload Identity Pool for GitHub Actions OIDC"
fi

echo "==> Ensuring OIDC Provider '${PROVIDER_ID}'..."
if gcloud iam workload-identity-pools providers describe "$PROVIDER_ID" \
    --workload-identity-pool="$POOL_ID" \
    --location=global --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud iam workload-identity-pools providers update-oidc "$PROVIDER_ID" \
        --workload-identity-pool="$POOL_ID" \
        --location=global \
        --project="$PROJECT_ID" \
        --issuer-uri="https://token.actions.githubusercontent.com" \
        --attribute-mapping="$ATTRIBUTE_MAPPING" \
        --attribute-condition="$ATTRIBUTE_CONDITION"
else
    gcloud iam workload-identity-pools providers create-oidc "$PROVIDER_ID" \
        --workload-identity-pool="$POOL_ID" \
        --location=global \
        --project="$PROJECT_ID" \
        --display-name="GitHub" \
        --issuer-uri="https://token.actions.githubusercontent.com" \
        --attribute-mapping="$ATTRIBUTE_MAPPING" \
        --attribute-condition="$ATTRIBUTE_CONDITION"
fi

echo "==> Ensuring Service Account '${SA_EMAIL}'..."
if gcloud iam service-accounts describe "$SA_EMAIL" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then
    echo "    Service account '${SA_EMAIL}' already exists."
else
    gcloud iam service-accounts create "$SA_NAME" \
        --project="$PROJECT_ID" \
        --display-name="guest-stay GitHub Actions deployer" \
        --description="Least-privilege deployer for jesco39/guest-stay on main"
fi

PRINCIPAL_SET="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}/attribute.repo_ref/${GITHUB_REPO}:${DEPLOY_REF}"
echo "==> Binding roles/iam.workloadIdentityUser for ${GITHUB_REPO}:${DEPLOY_REF}..."
gcloud iam service-accounts add-iam-policy-binding "$SA_EMAIL" \
    --project="$PROJECT_ID" \
    --role="roles/iam.workloadIdentityUser" \
    --member="$PRINCIPAL_SET" \
    --condition=None >/dev/null

echo "==> Ensuring project-level custom IAM role '${ROLE_ID}'..."
if gcloud iam roles describe "$ROLE_ID" --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud iam roles update "$ROLE_ID" \
        --project="$PROJECT_ID" \
        --title="guest-stay Deployer" \
        --description="Minimal project-level Compute read and operation-polling permissions for gcloud scp/ssh" \
        --permissions="$PROJECT_ROLE_PERMISSIONS" \
        --stage=GA >/dev/null
else
    gcloud iam roles create "$ROLE_ID" \
        --project="$PROJECT_ID" \
        --title="guest-stay Deployer" \
        --description="Minimal project-level Compute read and operation-polling permissions for gcloud scp/ssh" \
        --permissions="$PROJECT_ROLE_PERMISSIONS" \
        --stage=GA >/dev/null
fi

echo "==> Binding ${CUSTOM_ROLE_FULL} to ${SA_EMAIL} on project ${PROJECT_ID}..."
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${SA_EMAIL}" \
    --role="$CUSTOM_ROLE_FULL" \
    --condition=None >/dev/null

echo "==> Ensuring instance-level custom IAM role '${INSTANCE_ROLE_ID}'..."
if gcloud iam roles describe "$INSTANCE_ROLE_ID" --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud iam roles update "$INSTANCE_ROLE_ID" \
        --project="$PROJECT_ID" \
        --title="guest-stay Deployer (Instance)" \
        --description="Minimal instance-level Compute permissions to inject ephemeral SSH keys on dunnage" \
        --permissions="$INSTANCE_ROLE_PERMISSIONS" \
        --stage=GA >/dev/null
else
    gcloud iam roles create "$INSTANCE_ROLE_ID" \
        --project="$PROJECT_ID" \
        --title="guest-stay Deployer (Instance)" \
        --description="Minimal instance-level Compute permissions to inject ephemeral SSH keys on dunnage" \
        --permissions="$INSTANCE_ROLE_PERMISSIONS" \
        --stage=GA >/dev/null
fi

echo "==> Binding ${INSTANCE_ROLE_FULL} to ${SA_EMAIL} on instance ${VM_NAME} (${VM_ZONE})..."
gcloud compute instances add-iam-policy-binding "$VM_NAME" \
    --zone="$VM_ZONE" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:${SA_EMAIL}" \
    --role="$INSTANCE_ROLE_FULL" \
    --condition=None >/dev/null

echo "==> Binding roles/iam.serviceAccountUser on ${VM_SA_EMAIL} to ${SA_EMAIL}..."
gcloud iam service-accounts add-iam-policy-binding "$VM_SA_EMAIL" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:${SA_EMAIL}" \
    --role="roles/iam.serviceAccountUser" \
    --condition=None >/dev/null

PROVIDER_RESOURCE="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}/providers/${PROVIDER_ID}"

echo ""
echo "==> OIDC setup complete!"
echo "    Workload Identity Provider: ${PROVIDER_RESOURCE}"
echo "    Service Account:            ${SA_EMAIL}"
echo "    Allowed principal:          ${PRINCIPAL_SET}"
