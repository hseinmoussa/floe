# Changelog

All notable changes to this project will be documented in this file.

## [0.2.0] - 2026-02-14

### Added

- **Parallel steps** — `parallel do...end` macro groups steps for concurrent execution
- **Conditional branching** — `when:` option on steps for conditional skip/execute logic
- **External signals** — `wait_for` macro and `Floe.signal/3` for pause/resume workflows
- **Delayed start** — `delay:` and `scheduled_at:` options on `Floe.start/3`
- Group-based advancement engine with row-level locking for safe parallel completion
- Migration adds `group` and `type` columns to `floe_steps` table
- `:waiting` status for executions paused at signal steps
- `:skipped` status for conditionally bypassed steps
- Features demo script (`examples/features_demo.exs`)

## [0.1.0] - 2026-02-14

### Added

- Initial release
- Declarative workflow DSL with `use Floe.Workflow` and `step` macro
- Durable execution engine backed by Oban and Postgres
- Saga-pattern compensation with automatic reverse-order rollback
- Configurable retries with exponential/linear backoff
- Step timeouts
- Step context with workflow ID, step name, results, and attempt number
- Public API: `Floe.start/2`, `Floe.get/1`, `Floe.cancel/1`
- Ecto migration module (`Floe.Migration`)
