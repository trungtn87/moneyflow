# MoneyFlow

- Run application commands from `apps/mobile` and Worker commands from `apps/api`.
- Use integer VND and balanced, immutable posting batches. Derive financial totals from ledger entries.
- Use synthetic fixtures. Keep credentials out of source, logs and Android artifacts.
- Run the affected checks and update PROJECT_STATUS with observed evidence before changing a gate.
- Keep development separate from production data and use append-only SQL migrations.

## Efficient execution

- Treat the current user request and its referenced issue as the scope. For small fixes, inspect the affected files and implement directly; do not audit the whole repository or produce a long plan.
- Read additional code/docs only when needed to resolve a concrete dependency. Reuse existing architecture, components and tests. Do not reopen settled design decisions without evidence of a blocker.
- Make the smallest complete change. No unrelated refactoring, dependencies, formatting, feature additions or new reports. Preserve existing user changes.
- For broad tasks, split work into small verifiable milestones; complete the requested scope, not speculative improvements.
- Run targeted tests and checks first. Run broader checks when required by CI or affected by shared code, financial invariants, migrations, sync or security. Do not rerun unchanged passing checks without a reason. Never skip required checks to save tokens.
- If the same failure persists after two attempts, inspect the root cause before retrying. If blocked, report the exact error, evidence and next action; do not loop blindly or conceal failures.
- Stop when acceptance criteria are met. Do not repeatedly audit, rebuild, or polish completed work. Only build APKs, deploy or merge when requested or required by the task.
- Keep final reports concise: changes, affected files, checks (actual PASS/FAIL/NOT RUN), remaining blockers, commit/PR if applicable. Update PROJECT_STATUS when a gate changes, as required above.
