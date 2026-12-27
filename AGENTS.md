# Senketsu verification

Every pull request must run `bin/senketsu verify` and report the exact proved/total count in the PR. Require 100% of the applicable inventory, even when the change introduces no new rule.

For new or changed framework behavior, follow [docs/verification.md](docs/verification.md): update the rule inventory and source references, add or extend native Blood models, and require exhausted `Proof.Proved` results with normal and adverse witnesses. Preserve existing rule IDs and scenario tests. Never reduce coverage, bypass a failure or substitute test counts for proof receipts. State the boundaries of any model alongside the verification evidence.
