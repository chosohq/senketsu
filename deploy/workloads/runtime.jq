. as $plan
| .workloads
| to_entries as $items
| [$items[] as $source
   | $source.value.service_discovery | keys[] as $peer
   | [$source.key, $plan.placement[$peer]] | sort] | unique as $edges
| ($edges | to_entries | map({key:("link" + (.key|tostring)),value:.value})) as $links
| {
    networks: (reduce $links[] as $link ({}; .[$link.key] = {internal:true})
        + (reduce $items[] as $item ({}; .["host-" + $item.key] = {internal: ($item.value.hosted_gateways == [])}))),
    services: (reduce $items[] as $item ({};
      $item.key as $group | $item.value as $runtime
      | .[$group] = {
          image: $images[0][$group].image,
          pull_policy: "never",
          cap_drop: ["ALL"],
          security_opt: ["no-new-privileges:true"],
          read_only: true,
          stop_grace_period: "45s",
          networks: (["host-" + $group] + [$links[] | select(.value | index($group)) | .key]),
          environment: (reduce $runtime.service_discovery[] as $peer
            ({PORT:"9400",SENKETSU_BIND_ALL:"1",SENKETSU_DEV:"0"};
             .[$peer.env] = $peer.base_url)),
          ports: (if $runtime.hosted_gateways != [] then ["127.0.0.1::9400"] else [] end)
        }
      | if $images[0][$group].runtime_sha256 then
          .[$group].environment.SENKETSU_RUNTIME_SHA256 = $images[0][$group].runtime_sha256
          | .[$group].volumes = [{type:"bind", source:("./" + $group + ".runtime.json"),
              target:"/app/runtime.json", read_only:true, bind:{create_host_path:false}}]
        else . end))
  }
