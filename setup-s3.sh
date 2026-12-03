#!/usr/bin/env bash
# One-time AWS setup for hosting the site at https://$DOMAIN:
#   private S3 bucket -> CloudFront (Origin Access Control) with an ACM cert -> Route 53 alias.
#
# Usage: ./setup-s3.sh
#   Safe to re-run: each step skips resources that already exist.
#
# Environment:
#   DOMAIN   Site hostname, also used as the bucket name (default: clock.utild.com)
#   ZONE     Route 53 hosted zone that contains DOMAIN (default: utild.com)

set -euo pipefail

DOMAIN="${DOMAIN:-clock.utild.com}"
ZONE="${ZONE:-utild.com}"
BUCKET="$DOMAIN"
REGION="us-east-1"                                   # CloudFront certificates must live in us-east-1
CF_ZONE_ID="Z2FDTNDATAQYW2"                          # Fixed hosted zone ID for all CloudFront aliases
CACHE_POLICY_ID="658327ea-f89d-4fab-a63d-7e88639e58f6" # Managed "CachingOptimized" policy

export AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""

if [[ -t 1 ]]; then
  BLUE=$'\e[34m' GREEN=$'\e[32m' RED=$'\e[31m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
  BLUE='' GREEN='' RED='' BOLD='' RESET=''
fi
log()  { echo "${BLUE}[$(date '+%H:%M:%S')]${RESET} $*"; }
ok()   { echo "${GREEN}[$(date '+%H:%M:%S')] ✓${RESET} $*"; }
fail() { echo "${RED}[$(date '+%H:%M:%S')] ✗ $*${RESET}" >&2; exit 1; }
step() { echo; echo "${BOLD}==> $*${RESET}"; }

trap 'fail "Setup failed (line $LINENO). Re-run after fixing; finished steps will be skipped."' ERR

command -v aws >/dev/null || fail "'aws' is not installed or not on PATH."
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)" \
  || fail "Not logged in to AWS. Run: aws configure"
ok "AWS account $ACCOUNT_ID"

ZONE_ID="$(aws route53 list-hosted-zones-by-name --dns-name "$ZONE" --max-items 1 \
  --query "HostedZones[?Name=='$ZONE.'].Id | [0]" --output text | sed 's|/hostedzone/||')"
[[ "$ZONE_ID" != "None" && -n "$ZONE_ID" ]] || fail "No Route 53 hosted zone for $ZONE."
ok "Hosted zone $ZONE ($ZONE_ID)"

# ---------- Bucket ----------

step "S3 bucket $BUCKET"
if aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
  ok "Bucket already exists"
else
  aws s3api create-bucket --bucket "$BUCKET" >/dev/null
  ok "Created bucket"
fi
# Keep the bucket private; only CloudFront reads from it.
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
ok "Public access blocked"

# ---------- Certificate ----------

step "ACM certificate for $DOMAIN"
CERT_ARN="$(aws acm list-certificates --certificate-statuses PENDING_VALIDATION ISSUED \
  --query "CertificateSummaryList[?DomainName=='$DOMAIN'].CertificateArn | [0]" --output text)"
if [[ "$CERT_ARN" == "None" || -z "$CERT_ARN" ]]; then
  CERT_ARN="$(aws acm request-certificate --domain-name "$DOMAIN" --validation-method DNS \
    --query CertificateArn --output text)"
  ok "Requested certificate"
else
  ok "Found existing certificate"
fi

if [[ "$(aws acm describe-certificate --certificate-arn "$CERT_ARN" --query Certificate.Status --output text)" != "ISSUED" ]]; then
  # ACM takes a few seconds after the request to publish the validation record.
  for _ in $(seq 1 30); do
    read -r VAL_NAME VAL_VALUE < <(aws acm describe-certificate --certificate-arn "$CERT_ARN" \
      --query 'Certificate.DomainValidationOptions[0].ResourceRecord.[Name,Value]' --output text)
    [[ "$VAL_NAME" != "None" && -n "$VAL_NAME" ]] && break
    sleep 2
  done
  [[ "$VAL_NAME" != "None" && -n "$VAL_NAME" ]] || fail "ACM never provided a validation record."
  aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" --change-batch "{
    \"Changes\": [{\"Action\": \"UPSERT\", \"ResourceRecordSet\": {
      \"Name\": \"$VAL_NAME\", \"Type\": \"CNAME\", \"TTL\": 300,
      \"ResourceRecords\": [{\"Value\": \"$VAL_VALUE\"}]}}]}" >/dev/null
  log "Added DNS validation record; waiting for the certificate to be issued (usually a few minutes)..."
  aws acm wait certificate-validated --certificate-arn "$CERT_ARN"
fi
ok "Certificate issued"

# ---------- CloudFront ----------

step "CloudFront distribution"
OAC_NAME="$BUCKET-oac"
OAC_ID="$(aws cloudfront list-origin-access-controls \
  --query "OriginAccessControlList.Items[?Name=='$OAC_NAME'].Id | [0]" --output text)"
if [[ "$OAC_ID" == "None" || -z "$OAC_ID" ]]; then
  OAC_ID="$(aws cloudfront create-origin-access-control --origin-access-control-config \
    "Name=$OAC_NAME,SigningProtocol=sigv4,SigningBehavior=always,OriginAccessControlOriginType=s3" \
    --query OriginAccessControl.Id --output text)"
  ok "Created origin access control $OAC_ID"
else
  ok "Found origin access control $OAC_ID"
fi

DIST_ID="$(aws cloudfront list-distributions \
  --query "DistributionList.Items[?Aliases.Items && contains(Aliases.Items, '$DOMAIN')].Id | [0]" --output text)"
if [[ "$DIST_ID" == "None" || -z "$DIST_ID" ]]; then
  ORIGIN_ID="s3-$BUCKET"
  DIST_ID="$(aws cloudfront create-distribution --query Distribution.Id --output text --distribution-config "{
    \"CallerReference\": \"$DOMAIN-$(date +%s)\",
    \"Comment\": \"$DOMAIN\",
    \"Enabled\": true,
    \"Aliases\": {\"Quantity\": 1, \"Items\": [\"$DOMAIN\"]},
    \"DefaultRootObject\": \"index.html\",
    \"Origins\": {\"Quantity\": 1, \"Items\": [{
      \"Id\": \"$ORIGIN_ID\",
      \"DomainName\": \"$BUCKET.s3.$REGION.amazonaws.com\",
      \"OriginAccessControlId\": \"$OAC_ID\",
      \"S3OriginConfig\": {\"OriginAccessIdentity\": \"\"}}]},
    \"DefaultCacheBehavior\": {
      \"TargetOriginId\": \"$ORIGIN_ID\",
      \"ViewerProtocolPolicy\": \"redirect-to-https\",
      \"CachePolicyId\": \"$CACHE_POLICY_ID\",
      \"Compress\": true,
      \"AllowedMethods\": {\"Quantity\": 2, \"Items\": [\"GET\", \"HEAD\"]}},
    \"ViewerCertificate\": {
      \"ACMCertificateArn\": \"$CERT_ARN\",
      \"SSLSupportMethod\": \"sni-only\",
      \"MinimumProtocolVersion\": \"TLSv1.2_2021\"},
    \"PriceClass\": \"PriceClass_100\",
    \"HttpVersion\": \"http2and3\",
    \"IsIPV6Enabled\": true}")"
  ok "Created distribution $DIST_ID"
else
  ok "Found distribution $DIST_ID"
fi
DIST_DOMAIN="$(aws cloudfront get-distribution --id "$DIST_ID" --query Distribution.DomainName --output text)"

# Let only this distribution read the bucket.
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "{
  \"Version\": \"2012-10-17\",
  \"Statement\": [{
    \"Sid\": \"AllowCloudFrontRead\",
    \"Effect\": \"Allow\",
    \"Principal\": {\"Service\": \"cloudfront.amazonaws.com\"},
    \"Action\": \"s3:GetObject\",
    \"Resource\": \"arn:aws:s3:::$BUCKET/*\",
    \"Condition\": {\"StringEquals\": {
      \"AWS:SourceArn\": \"arn:aws:cloudfront::$ACCOUNT_ID:distribution/$DIST_ID\"}}}]}"
ok "Bucket policy allows reads from $DIST_ID only"

# ---------- DNS ----------

step "Route 53 alias $DOMAIN -> $DIST_DOMAIN"
aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" --change-batch "{
  \"Changes\": [
    {\"Action\": \"UPSERT\", \"ResourceRecordSet\": {\"Name\": \"$DOMAIN\", \"Type\": \"A\",
      \"AliasTarget\": {\"HostedZoneId\": \"$CF_ZONE_ID\", \"DNSName\": \"$DIST_DOMAIN\", \"EvaluateTargetHealth\": false}}},
    {\"Action\": \"UPSERT\", \"ResourceRecordSet\": {\"Name\": \"$DOMAIN\", \"Type\": \"AAAA\",
      \"AliasTarget\": {\"HostedZoneId\": \"$CF_ZONE_ID\", \"DNSName\": \"$DIST_DOMAIN\", \"EvaluateTargetHealth\": false}}}]}" >/dev/null
ok "A and AAAA records point at CloudFront"

echo
ok "${BOLD}Setup complete.${RESET} The distribution can take ~5–15 min to finish deploying."
echo "   Deploy with: ./deploy.sh --target s3"
