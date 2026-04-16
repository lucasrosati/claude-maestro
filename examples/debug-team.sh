#!/bin/bash
# Debug Team Pattern
# Competing hypotheses — each agent investigates a different theory about a bug.
# Uses --no-worktrees since agents are reading/investigating, not editing.
#
# Customize the task (-t) and hypotheses for your specific bug.
#
# Usage: bash examples/debug-team.sh

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

"$SCRIPT_DIR/orchestra.sh" start --no-worktrees \
  -t "Users report intermittent 500 errors on /api/checkout since last deploy" \
  --agent "Hypothesis: RACE CONDITION in inventory check.
Investigate:
- Check for concurrent writes to the same resource
- Look for missing transactions or locks
- Review database isolation levels
- Check if the bug correlates with high traffic
Write your findings and evidence to .orchestra/status/agent-0.md" \
  --agent "Hypothesis: EXTERNAL API TIMEOUT from payment gateway.
Investigate:
- Check timeout configurations for external HTTP calls
- Look for missing retry logic or circuit breakers
- Review error handling in payment integration
- Check if the gateway had incidents at the reported times
Write your findings and evidence to .orchestra/status/agent-1.md" \
  --agent "Hypothesis: DATA CORRUPTION from recent migration.
Investigate:
- Review the last 5 migrations for data integrity issues
- Check for NULL values in required columns
- Look for foreign key violations
- Compare schema expectations with actual data
Write your findings and evidence to .orchestra/status/agent-2.md"
