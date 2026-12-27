#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
SENKETSU_ENTRY=storefront.api.main bin/senketsu plan >"$work/catalog"
layout=deploy/isolated/topology.json
grants=deploy/roles/grants.json
cat >"$work/aws" <<'JSON'
{
  "bucket":{"invoices":"shop-receipts","unused":"unrelated"},
  "secret":{"ReportsKey":"arn:aws:secretsmanager:us-east-1:111122223333:secret:reports-abcdef"},
  "topic":{"order-placed":"arn:aws:sns:us-east-1:111122223333:placed"},
  "subscription":{"issue-receipt":"https://sqs.us-east-1.amazonaws.com/111122223333/receipts"}
}
JSON
cat >"$work/gcp" <<'JSON'
{
  "bucket":{"invoices":"shop-receipts","unused":"unrelated"},
  "secret":{"ReportsKey":"projects/team/secrets/reports"},
  "topic":{"order-placed":"projects/team/topics/placed"},
  "subscription":{"issue-receipt":"projects/team/subscriptions/receipts"}
}
JSON
preview() {
    bin/senketsu package permissions "$work/catalog" "$layout" development "$1" "$work/$1" "$2"
}
reject() {
    if preview "$@" >"$work/out" 2>"$work/err"; then printf 'Unexpected grant accepted\n' >&2; exit 1; fi
    [[ ! -s $work/out && -s $work/err ]]
}
preview aws "$grants" >"$work/iam"
jq -e '
    .roles.api.policy.Statement as $api | .roles.worker.policy.Statement as $worker |
    ($api | map(.Action) | sort) == ["s3:GetObject","s3:ListBucket","secretsmanager:GetSecretValue"] and
    ($worker | map(.Action) | sort) == ["s3:GetObject","s3:PutObject","sns:Publish","sqs:ChangeMessageVisibility","sqs:DeleteMessage","sqs:ReceiveMessage"] and
    any($worker[]; .Action=="s3:PutObject" and .Resource=="arn:aws:s3:::shop-receipts/*" and .Condition.Null["s3:if-none-match"]=="false") and
    all($worker[] | select(.Action|startswith("sqs:")); .Resource=="arn:aws:sqs:us-east-1:111122223333:receipts") and
    all($api[], $worker[]; .Effect=="Allow" and .Resource!="*") and
    (tostring|contains("unrelated")|not)
' "$work/iam" >/dev/null
preview gcp "$grants" >"$work/gcp-iam"
jq -e '
  ([.roles.api.bindings[].permissions[]] | sort) == ["secretmanager.versions.access","storage.objects.get"] and
  ([.roles.worker.bindings[].permissions[]] | sort) ==
    ["pubsub.subscriptions.consume","pubsub.topics.publish","storage.objects.create","storage.objects.get"] and
  any(.roles.worker.bindings[]; .resource == "//pubsub.googleapis.com/projects/team/subscriptions/receipts") and
  (tostring|contains("unrelated")|not)
' "$work/gcp-iam" >/dev/null
for change in 'del(.api)' '.api.secret.ReportsKey=["sign-download"]' '.api.bucket.invoices+=["put"]' \
    '.api.topic=.worker.topic' '.extra=.worker' '.worker.secret=.api.secret' '.worker.bucket.invoices+=["put"]' \
    '.worker.bucket.invoices+=["get"]' '.worker.bucket.invoices=["delete"]'; do
    jq "$change" "$grants" >"$work/bad"
    reject aws "$work/bad"
    reject gcp "$work/bad"
done
jq '.worker.bucket.invoices=["put"]' "$grants" >"$work/replace"
reject gcp "$work/replace"
jq '.worker.bucket.invoices|=reverse' "$grants" >"$work/reordered"
preview aws "$work/reordered" | cmp - "$work/iam"
jq '.api.bucket.invoices=["attrs","get-range","get-version","attrs-version","list-versions"]
    | .worker.bucket.invoices=["attrs","create-with-attrs","replace-metadata-if-match"]' "$grants" >"$work/objects"
for target in aws gcp; do
    reject "$target" "$work/objects"
    mv "$work/$target" "$work/base"
    jq -L bin 'include "object-scopes"; reduce (object_scopes|keys[]) as $op (.;
        .[$op]={invoices:.bucket.invoices})' "$work/base" >"$work/$target"
    bin/senketsu package plan "$work/catalog" "$layout" development "$target" "$work/$target" | jq -e '
        (.workloads.api.provider_bindings | has("get-range") and (has("put-if-match")|not)) and
        (.workloads.worker.provider_bindings | has("put-if-match") and (has("list-versions")|not)) and
        all(.workloads[].provider_bindings; has("delete-version")|not)
    ' >/dev/null
    jq '.worker.bucket.invoices=["replace-metadata-if-match"]' "$work/objects" >"$work/no-read"
    reject "$target" "$work/no-read"
    jq '.worker.bucket.invoices=["attrs","delete-version"]' "$work/objects" >"$work/no-delete"
    reject "$target" "$work/no-delete"
done
preview aws "$work/objects" | jq -e '
    (.roles.api.policy.Statement | map(.Action) | sort) ==
        ["s3:GetObject","s3:GetObjectVersion","s3:ListBucket","s3:ListBucketVersions","secretsmanager:GetSecretValue"] and
    any(.roles.api.policy.Statement[]; .Action=="s3:ListBucketVersions" and .Resource=="arn:aws:s3:::shop-receipts") and
    any(.roles.worker.policy.Statement[]; .Action=="s3:PutObject" and .Condition.Null["s3:if-match"]=="false")
' >/dev/null
preview gcp "$work/objects" | jq -e '
    any(.roles.api.bindings[]; .permissions==["storage.objects.get","storage.objects.list"]) and
    any(.roles.worker.bindings[]; .permissions==["storage.objects.create","storage.objects.get","storage.objects.update"])
' >/dev/null
jq '.worker.bucket.invoices=["attrs","put-if-match"]' "$work/objects" >"$work/conditional"
reject gcp "$work/conditional"
preview aws "$work/conditional" | jq -e '
    any(.roles.worker.policy.Statement[]; .Action=="s3:PutObject" and .Condition.Null["s3:if-match"]=="false")
' >/dev/null
mv "$work/aws" "$work/base"
jq '."attrs".invoices="different"' "$work/base" >"$work/aws"
reject aws "$work/objects"
mv "$work/base" "$work/aws"
jq '.uses|=map(select(.action!="list"))' "$work/catalog" >"$work/restricted"
mv "$work/restricted" "$work/catalog"
preview aws "$grants" | jq -e 'all(.roles.api.policy.Statement[]; .Action != "s3:ListBucket")' >/dev/null
jq '.uses += [{service:"fulfillment",kind:"bucket",name:"invoices",action:"delete"}]' "$work/catalog" >"$work/deletion"
mv "$work/deletion" "$work/catalog"
for target in aws gcp; do
    for change in '["put-if-match","delete"]' '["delete-if-match"]'; do
        jq ".worker.bucket.invoices=$change" "$grants" >"$work/no-read"
        reject "$target" "$work/no-read"
        jq '.worker.bucket.invoices+=["get-version"]' "$work/no-read" >"$work/archive"
        reject "$target" "$work/archive"
        jq '.worker.bucket.invoices+=["get"]' "$work/no-read" >"$work/live"
        preview "$target" "$work/live" >/dev/null
    done
done
printf 'Offline IAM: resource scoping, conditional puts, bridge roles and denied privilege increases passed\n'
