#!/usr/bin/env bash
# Build the site and upload it to the bucket(s) that serve it.
#
# Usage: ./deploy.sh [--target gcs|s3|all] [--dry-run]
#   --target    Where to deploy (default: all)
#                 gcs  GCS bucket behind Cloudflare  (https://clock.danieldigiovanni.com)
#                 s3   S3 bucket behind CloudFront   (https://clock.utild.com; set up with ./setup-s3.sh)
#   --dry-run   Build and show what would be uploaded or deleted, without changing any bucket.
#
# Environment:
#   GCS_BUCKET  GCS bucket name (default: clock.danieldigiovanni.com)
#   S3_BUCKET   S3 bucket name, also the CloudFront alias (default: clock.utild.com)

set -euo pipefail

GCS_BUCKET="${GCS_BUCKET:-${BUCKET:-clock.danieldigiovanni.com}}"
S3_BUCKET="${S3_BUCKET:-clock.utild.com}"
DIST_DIR="dist"
DRY_RUN=false
TARGET="all"

export AWS_PAGER=""

# ---------- Logging ----------

if [[ -t 1 ]]; then
  BLUE=$'\e[34m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
  BLUE='' GREEN='' YELLOW='' RED='' BOLD='' RESET=''
fi

timestamp() { date '+%H:%M:%S'; }
log()  { echo "${BLUE}[$(timestamp)]${RESET} $*"; }
ok()   { echo "${GREEN}[$(timestamp)] ✓${RESET} $*"; }
warn() { echo "${YELLOW}[$(timestamp)] !${RESET} $*" >&2; }
fail() { echo "${RED}[$(timestamp)] ✗ $*${RESET}" >&2; exit 1; }
step() { echo; echo "${BOLD}==> $*${RESET}"; }

trap 'fail "Deploy failed (line $LINENO). Nothing after this step ran."' ERR

# ---------- Arguments ----------

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=true ;;
    --target) [[ $# -ge 2 ]] || fail "--target needs a value: gcs, s3 or all"; TARGET="$2"; shift ;;
    --target=*) TARGET="${1#*=}" ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "Unknown option: $1 (try --help)" ;;
  esac
  shift
done

case "$TARGET" in
  gcs) DO_GCS=true  DO_S3=false ;;
  s3)  DO_GCS=false DO_S3=true ;;
  all) DO_GCS=true  DO_S3=true ;;
  *) fail "Unknown target: $TARGET (use gcs, s3 or all)" ;;
esac

# Run from the project root regardless of where the script is called from.
cd "$(dirname "$0")"

# ---------- Preflight ----------

step "Checking prerequisites"

command -v npm >/dev/null || fail "'npm' is not installed or not on PATH."
ok "npm $(npm --version)"

if $DO_GCS; then
  command -v gcloud >/dev/null || fail "'gcloud' is not installed or not on PATH."
  ACCOUNT="$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null | head -n1 || true)"
  [[ -n "$ACCOUNT" ]] || fail "Not logged in to gcloud. Run: gcloud auth login"
  ok "gcloud logged in as $ACCOUNT"

  gcloud storage buckets describe "gs://$GCS_BUCKET" --format='value(name)' >/dev/null 2>&1 \
    || fail "Can't access gs://$GCS_BUCKET. Check the bucket name and that $ACCOUNT has access."
  ok "Bucket gs://$GCS_BUCKET is reachable"
fi

if $DO_S3; then
  command -v aws >/dev/null || fail "'aws' is not installed or not on PATH."
  AWS_ARN="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null || true)"
  [[ -n "$AWS_ARN" ]] || fail "Not logged in to AWS. Run: aws configure"
  ok "AWS logged in as $AWS_ARN"

  aws s3api head-bucket --bucket "$S3_BUCKET" >/dev/null 2>&1 \
    || fail "Can't access s3://$S3_BUCKET. Run ./setup-s3.sh first, or check your AWS permissions."
  ok "Bucket s3://$S3_BUCKET is reachable"

  CF_DIST_ID="$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Aliases.Items && contains(Aliases.Items, '$S3_BUCKET')].Id | [0]" \
    --output text 2>/dev/null || true)"
  [[ -n "$CF_DIST_ID" && "$CF_DIST_ID" != "None" ]] \
    || fail "No CloudFront distribution has the alias $S3_BUCKET. Run ./setup-s3.sh first."
  ok "CloudFront distribution $CF_DIST_ID"
fi

if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  warn "You have uncommitted changes; they will be included in this deploy."
fi

# ---------- Build ----------

step "Building"

if [[ ! -d node_modules ]]; then
  log "node_modules missing, installing dependencies..."
  npm ci
fi

log "Running vite build..."
npm run build --silent
[[ -f "$DIST_DIR/index.html" ]] || fail "Build did not produce $DIST_DIR/index.html."

FILE_COUNT="$(find "$DIST_DIR" -type f | wc -l | tr -d ' ')"
DIST_SIZE="$(du -sh "$DIST_DIR" | cut -f1)"
ok "Built $FILE_COUNT files ($DIST_SIZE) into $DIST_DIR/"

EXPECTED_JS="$(grep -o 'assets/index-[^"]*\.js' "$DIST_DIR/index.html" | head -n1)"

# ---------- Verify helper ----------

# verify <url> <hint shown if the live site is stale>
verify() {
  local url="$1" stale_hint="$2" html
  step "Verifying $url"
  if ! command -v curl >/dev/null; then
    warn "curl not installed; skipping verification."
  elif html="$(curl -fsSL --max-time 15 "$url/?nocache=$(date +%s)")"; then
    if grep -q "$EXPECTED_JS" <<<"$html"; then
      ok "Live site is serving the new build ($EXPECTED_JS)"
    else
      warn "Live site is not serving $EXPECTED_JS yet. $stale_hint"
    fi
  else
    warn "Couldn't fetch $url."
  fi
}

# ---------- GCS ----------

deploy_gcs() {
  if $DRY_RUN; then
    step "Dry run: changes that would be made to gs://$GCS_BUCKET"
    gcloud storage rsync "$DIST_DIR" "gs://$GCS_BUCKET" \
      --recursive --delete-unmatched-destination-objects --dry-run
    return
  fi

  step "Uploading to gs://$GCS_BUCKET"
  log "Syncing $DIST_DIR/ (removing files that are no longer in the build)..."
  gcloud storage rsync "$DIST_DIR" "gs://$GCS_BUCKET" \
    --recursive --delete-unmatched-destination-objects
  ok "Files synced"

  # Asset filenames are content-hashed, but index.html keeps its name, so browsers must always revalidate it.
  log "Setting Cache-Control: no-cache on index.html..."
  gcloud storage objects update "gs://$GCS_BUCKET/index.html" --cache-control="no-cache" >/dev/null
  ok "index.html will not be cached stale"

  verify "https://$GCS_BUCKET" \
    "Cloudflare may be caching the old index.html, or the tunnel may be down; purge the cache in the Cloudflare dashboard if it doesn't update soon."
}

# ---------- S3 ----------

deploy_s3() {
  if $DRY_RUN; then
    step "Dry run: changes that would be made to s3://$S3_BUCKET"
    aws s3 sync "$DIST_DIR" "s3://$S3_BUCKET" --delete --dryrun
    return
  fi

  step "Uploading to s3://$S3_BUCKET"
  log "Syncing $DIST_DIR/ (removing files that are no longer in the build)..."
  aws s3 sync "$DIST_DIR" "s3://$S3_BUCKET" --delete --exclude index.html --only-show-errors
  # Upload index.html last, so it never references assets that aren't there yet.
  aws s3 cp "$DIST_DIR/index.html" "s3://$S3_BUCKET/index.html" \
    --cache-control "no-cache" --content-type "text/html; charset=utf-8" --only-show-errors
  ok "Files synced (index.html uploaded with Cache-Control: no-cache)"

  log "Invalidating index.html in CloudFront..."
  local inv_id
  inv_id="$(aws cloudfront create-invalidation --distribution-id "$CF_DIST_ID" \
    --paths "/" "/index.html" --query Invalidation.Id --output text)"
  aws cloudfront wait invalidation-completed --distribution-id "$CF_DIST_ID" --id "$inv_id"
  ok "CloudFront invalidation $inv_id complete"

  verify "https://$S3_BUCKET" \
    "If this is the first deploy, the CloudFront distribution may still be rolling out (up to ~15 min)."
}

if $DO_GCS; then deploy_gcs; fi
if $DO_S3;  then deploy_s3;  fi

echo
if $DRY_RUN; then
  ok "Dry run complete. Nothing was uploaded."
else
  if $DO_GCS; then ok "${BOLD}Deployed to https://$GCS_BUCKET${RESET}"; fi
  if $DO_S3;  then ok "${BOLD}Deployed to https://$S3_BUCKET${RESET}";  fi
fi
