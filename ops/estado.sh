#!/usr/bin/env bash
# STUVVION status from your Mac. Read-only: nothing is changed.
# Requirements: aws (profile with access to account 360992044542), authenticated gh, dig.
# Usage: bash estado.sh
REGION=us-east-1
INSTANCE=i-0d351ee8cdc505bdc
ORG=stuvvion-corp
DOMAIN=stuvvion.com

ok()   { printf '  [OK]    %s\n' "$1"; }
warn() { printf '  [FALTA] %s\n' "$1"; }

echo "== 1. Instance =="
read -r STATE IP < <(aws ec2 describe-instances --instance-ids "$INSTANCE" --region "$REGION" \
  --query 'Reservations[0].Instances[0].[State.Name,PublicIpAddress]' --output text)
[ "$STATE" = running ] && ok "instance $STATE, IP $IP" || warn "instance in a given state: $STATE"

echo "== 2. DNS (should aim for $IP) =="
for h in api shop cms manager; do
  got=$(dig +short A "$h.$DOMAIN" @1.1.1.1 | head -1)
  [ "$got" = "$IP" ] && ok "$h.$DOMAIN -> $got" || warn "$h.$DOMAIN -> ${got:-sin registro}"
done

echo "== 3. IAM: sub format (must include @<org ID>) =="
aws iam get-role --role-name stuvvion-github-deploy \
  --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition.StringLike."token.actions.githubusercontent.com:sub"' \
  --output text | tr '\t' '\n' | sed 's/^/  /'

echo "== 4. ECR: published images =="
for r in management-api stuvcommerce-api stuvgraph-cms stuvgraph-api stuvgraph-app manager-web; do
  tags=$(aws ecr describe-images --repository-name "stuvvion/$r" --region "$REGION" \
    --query 'imageDetails[].imageTags[]' --output text 2>&1)
  [ -n "$tags" ] && ok "$r: $tags" || warn "$r: without images"
done

echo "== 5. GitHub by repository =="
for r in management stuvcommerce stuvgraph-cms stuvgraph-api stuvgraph-app manager; do
  vars=$(gh variable list --repo "$ORG/$r" 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
  wfs=$(gh workflow list --repo "$ORG/$r" 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
  echo "  -- $r"
  echo "     variables: ${vars:-ninguna}"
  echo "     workflows: ${wfs:-ninguno}"
  gh run list --repo "$ORG/$r" --limit 3 --json workflowName,headBranch,status,conclusion \
    --jq '.[] | "     run: \(.workflowName) \(.headBranch) \(.status)/\(.conclusion)"' 2>/dev/null
done

echo
echo "Server status: access via SSM and check 'docker compose ps', the *_TAG variables in .env, and the certificate."