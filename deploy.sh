#!/usr/bin/env bash
# Puts trashdashclean.com live: the site's files into /data/www/trashdash on the TeamUpCore server, which its Caddy
# serves (teamupcore repo, deploy/teamupcore/server/Caddyfile, the trashdashclean.com block). Only that folder changes.
#   AWS_PROFILE=teamupcore ./deploy.sh
set -euo pipefail
export AWS_REGION=us-east-1 AWS_PAGER=""
cd "$(dirname "$0")"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
[ "$ACCOUNT" = "685998059874" ] || { echo "Refusing: account $ACCOUNT is not TeamUpCore's (685998059874)."; exit 1; }
param() { aws ssm get-parameter --name "/teamupcore/prod/deploy/$1" --query Parameter.Value --output text; }
BUCKET=$(param DEPLOY_BUCKET)
IID=$(param INSTANCE_ID)
KEY=release/trashdash.tgz

TGZ=$(mktemp -t trashdash-site).tgz
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -czf "$TGZ" index.html favicon.png og-image.png
aws s3 cp "$TGZ" "s3://$BUCKET/$KEY" --only-show-errors
rm -f "$TGZ"

# Unpack next to the live copy, then swap folders, so visitors never see a half-copied site.
PARAMS=$(python3 - "$BUCKET" "$KEY" <<'PY'
import json, sys
bucket, key = sys.argv[1:]
cmd = f"""set -euo pipefail
mkdir -p /data/www && cd /data/www
aws s3 cp s3://{bucket}/{key} /tmp/trashdash.tgz --only-show-errors
rm -rf trashdash.new trashdash.old && mkdir trashdash.new
tar -xzf /tmp/trashdash.tgz -C trashdash.new && chmod -R a+rX trashdash.new
if [ -d trashdash ]; then mv trashdash trashdash.old; fi
mv trashdash.new trashdash && rm -rf trashdash.old /tmp/trashdash.tgz
echo "TrashDash files: $(find trashdash -type f | wc -l)"
"""
print(json.dumps({"commands": cmd.strip().splitlines()}))
PY
)
CMD=$(aws ssm send-command --instance-ids "$IID" --document-name AWS-RunShellScript --comment "trashdashclean.com website" \
  --parameters "$PARAMS" --query Command.CommandId --output text)
echo "Deploying TrashDash on $IID (command $CMD)…"
while :; do
  STATUS=$(aws ssm get-command-invocation --command-id "$CMD" --instance-id "$IID" --query Status --output text 2>/dev/null || echo Pending)
  case $STATUS in Pending|InProgress|Delayed) sleep 3 ;; *) break ;; esac
done
aws ssm get-command-invocation --command-id "$CMD" --instance-id "$IID" --query '[StandardOutputContent,StandardErrorContent]' --output text
[ "$STATUS" = Success ] || { echo "Deploy failed: $STATUS"; exit 1; }
echo "Live: https://trashdashclean.com"
