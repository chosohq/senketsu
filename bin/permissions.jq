def require(ok; message): if ok then . else error("permissions: " + message) end;
def bridge: . == "bucket" or . == "secret" or . == "topic" or . == "subscription";
def operation:
  {
    bucket:{get:"read",create:"write",put:"write",list:"list",delete:"delete"},
    secret:{get:"read"},topic:{publish:"publish"},subscription:{pull:"consume",ack:"consume",retry:"consume"}
  };

def requested($role; $workload):
  require(type == "object" and length > 0; "expected nonempty grants for each provider role")
  | [to_entries[] | .key as $kind
     | require($kind | bridge; "unsupported provider grant group")
     | .value | require(type == "object" and length > 0; "no grant targets")
     | to_entries[] | .key as $name | .value
     | require(type == "array" and length > 0 and length == (unique|length)
         and all(.[]; type == "string") and ((index("put") != null and index("create") != null) | not);
         "expected distinct operations without conflicting write modes")
     | .[] as $action
     | operation[$kind][$action] as $permission
     | $workload.provider_bindings[$kind][$name] as $id
     | require($id != null and $permission != null and any($workload.workload_grants[];
          .kind == $kind and .name == $name and .action == $permission);
          "operation not authorized by the declared uses of \($role)")
     | {kind:$kind,name:$name,action:$action,id:$id}]
  | sort_by(.kind,.name,.action);

def aws:
  .id as $id
  | if .kind == "bucket" then
      {Effect:"Allow", Action:({get:"s3:GetObject",put:"s3:PutObject",create:"s3:PutObject",
          list:"s3:ListBucket",delete:"s3:DeleteObject"}[.action]),
        Resource:("arn:aws:s3:::" + $id + (if .action == "list" then "" else "/*" end))}
      + (if .action == "create" then {Condition:{Null:{"s3:if-none-match":"false"}}} else {} end)
    elif .kind == "subscription" then
      ($id | capture("\\Ahttps://sqs\\.(?<region>[a-z0-9-]+)\\.amazonaws\\.com/(?<account>[0-9]{12})/(?<queue>[A-Za-z0-9_-]+)\\z")) as $q
      | {Effect:"Allow",Action:({pull:"sqs:ReceiveMessage",ack:"sqs:DeleteMessage",retry:"sqs:ChangeMessageVisibility"}[.action]),
         Resource:"arn:aws:sqs:\($q.region):\($q.account):\($q.queue)"}
    else {Effect:"Allow",Action:(if .kind == "topic" then "sns:Publish" else "secretsmanager:GetSecretValue" end),
          Resource:$id} end;

def gcp:
  if .kind == "bucket" then
    {resource:("//storage.googleapis.com/projects/_/buckets/" + .id),
     permission:({get:"storage.objects.get",create:"storage.objects.create",put:"storage.objects.create",
       list:"storage.objects.list",delete:"storage.objects.delete"}[.action])}
  elif .kind == "secret" then {resource:("//secretmanager.googleapis.com/" + .id),permission:"secretmanager.versions.access"}
  else {resource:("//pubsub.googleapis.com/" + .id),
    permission:(if .kind == "topic" then "pubsub.topics.publish" else "pubsub.subscriptions.consume" end)} end;

def preview($target; $role; $workload):
  requested($role; $workload) as $ops
  | require(all($workload.provider_bindings[]; ([.[]]|length)==([.[]]|unique|length));
       "ambiguous physical resource binding")
  | if $target == "aws" then
      [$ops[] | select(.kind=="bucket" and .action=="get") | . as $read
       | select(any($workload.workload_grants[]; .kind=="bucket" and .name==$read.name and .action=="list"))
       | .action="list"] as $listing
      | {operations:$ops, policy:{Version:"2012-10-17",Statement:(($ops + $listing) | map(aws) | unique)}}
    else
      require(all($ops[] | select(.kind=="bucket" and .action=="put"); .name as $bucket
        | any($ops[]; .kind=="bucket" and .name==$bucket and .action=="delete"));
        "a replacing GCS put requires explicit delete permission; use create for new objects only")
      | {operations:$ops, bindings:($ops | map(gcp) | group_by(.resource)
         | map({resource:.[0].resource,permissions:(map(.permission) | unique)}))}
    end;

try (
  . as $plan | $grants[0]
  | require(type == "object" and length > 0 and (keys - ["api","worker"] == [])
      and keys == ([$plan.workloads | to_entries[] | select(.value.provider_bindings != {}) | .key] | sort);
      "grant roles must match the provider workloads")
  | {metadata:$plan.metadata, roles:with_entries(.key as $role |
      .value |= preview($plan.metadata.target; $role; $plan.workloads[$role]))}
) catch error(if startswith("permissions: ") then . else "invalid permission inputs" end)
