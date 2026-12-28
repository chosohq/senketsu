# Verification accounting

The finite decisions use the native gate itself: an in-memory checkout with
one registered pair and two rules, a compiler argv/environment, and captured
child results with a two-receipt test, a negative control and an unrelated
skip. Edits represent missing, stale, duplicated and conflicting evidence.
The checkout, compiler and harness are trusted inputs; this is not a proof
of the compiler, arbitrary Blood syntax, arbitrary JSON, filesystem or
process behavior, witness semantics or the truth of forged receipt text.
The harness still checks each graph and both witnesses before printing.
The accounting tests and real uncached repository runs are independent checks.

| Rule | Source | Contract |
| --- | --- | --- |
| accounting-areas | sdk/cmd/launcher/proofcheck/inventory.blood:36 | Every required area has both files; a missing pair or unregistered file cannot silently change the inventory. |
| accounting-anchor | sdk/cmd/launcher/proofcheck/inventory.blood:65 | Only distinct, area-qualified rows with a nonblank repository source line can enter the denominator. |
| accounting-bindings | sdk/cmd/launcher/proofcheck/inventory.blood:109 | Every rule maps once to an owned, distinct model, with the first rule naming the group. |
| accounting-invocation | sdk/cmd/launcher/proofcheck/main.blood:3 | Force an uncached frozen compiler test run, preserving the application environment and limiting only the focused selection. |
| accounting-child | sdk/cmd/launcher/proofcheck/main.blood:20 | Neither a failed, interrupted, timed-out or truncated child nor malformed output can certify coverage. |
| accounting-run | sdk/cmd/launcher/proofcheck/receipt.blood:72 | A listing, refusal, failure, cached verdict or omitted execution prevents success. |
| accounting-execution | sdk/cmd/launcher/proofcheck/receipt.blood:84 | Each proof must complete once on native without refusal, cache, skipped work or exhausted budget. |
| accounting-control | sdk/cmd/launcher/proofcheck/receipt.blood:99 | The independent counterexample test must complete exactly once, never increasing the proved count. |
| accounting-receipts | sdk/cmd/launcher/proofcheck/receipt.blood:50 | Count only ordered, complete Proved markers with positive graph sizes and representable totals. |
| accounting-counts | sdk/cmd/launcher/proofcheck/receipt.blood:106 | Reconcile the child totals with its choices; unrelated skips are not proofs and cannot inflate either summary. |
