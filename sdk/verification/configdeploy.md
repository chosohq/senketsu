# Scoped configuration deployment

These finite decisions use the native catalog, topology, merge, schema,
audience, runtime and startup functions with two services. The fan-out check
uses repeated labels to isolate cardinality just below, at and above the
expansion limit, independent of service name validation. Inputs partition
owner labels, explicit reads, environment, valid and invalid layers, missing
fields, integer boundaries, same-name declarations, duplicate entries,
foreign recipients, schema disagreement, and equal or split app-wide values.
Publication budgets use exact and one-byte-short witnesses. The policy model
checks the service and workload implications of the same audience projection;
it does not execute jq. `tests/config-deploy.sh` exercises real policy,
baseline, local resource filtering, packaging, rejection and recovery.

Trust the compiled catalog and the image's immutable projection, not a release
file's claimed schema. The models use synthetic values and in-memory settings;
they do not prove the compiler, native codecs, Bash, jq, Docker, filesystem,
checksum, platform overrides or conformance of every possible JSON schema.
The scope is a single package or startup, not consensus between independently
administered deployments.

| Rule | Source | Safety contract |
| --- | --- | --- |
| configdeploy-audience | sdk/workloads/config_values.blood:26 | Service values reach only their authorized owner, shared values only explicit hosted readers, and global values every host without an explicit read. |
| configdeploy-fanout | sdk/workloads/config_values.blood:38 | Accept at most 65,536 projected declaration and reader pairs, accounting for every host of a global config. |
| configdeploy-policy | bin/policy.jq:137 | Account for implicit global access in service and colocated workload policy, retaining shared and global owners without synthesizing catalog uses. |
| configdeploy-owner | sdk/workloads/config_deploy.blood:21 | Each supplied value must match its exact deployment owner and an accessible declaration; an empty or unknown scope cannot inject settings. |
| configdeploy-legacy | sdk/workloads/config_deploy.blood:25 | A schema-less counter in a typed package remains limited to integers from zero through 2147483647, including overlays. |
| configdeploy-overlay | sdk/workloads/config_deploy.blood:54 | Both layers must be valid even when an override is inactive or replaces an invalid base; preview applies merge-patch and validates the resolved fields. |
| configdeploy-precision | sdk/workloads/config_deploy.blood:59 | Carry admitted signed and unsigned 64-bit integers through merge and projection exactly, and refuse out-of-range integers and fractions. |
| configdeploy-secret | sdk/workloads/config_deploy.blood:60 | Reject inline secret fields and undeclared bindings; successful projection carries only the admitted public document, not secret codec placeholders. |
| configdeploy-single | sdk/workloads/config_values.blood:77 | A supplied app-wide value must be the same for every authorized hosted recipient; never admit unassigned values. |
| configdeploy-wire | sdk/workloads/config_values.blood:103 | Each injected value identifies one unambiguous declaration, never a foreign service, duplicate recipient or second value for that declaration. |
| configdeploy-authority | sdk/workloads/config_values.blood:61 | The image's schema, not an injected replacement, decides admission; an omitted value must admit empty-object defaults. |
| configdeploy-budget | sdk/workloads/config_values.blood:94 | Charge every projected copy and refuse publication if the expansion budget would be exceeded. |
| configdeploy-startup | sdk/workloads/bindings.blood:130 | Native workload startup refuses missing required, malformed, duplicate, wrongly typed or improperly scoped values before exposing services. |
