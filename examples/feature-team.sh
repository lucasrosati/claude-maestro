#!/bin/bash
# Feature Team Pattern
# One architect (lead) designs the structure, then implementers build in parallel,
# and a tester follows behind writing integration tests.
#
# Usage: bash examples/feature-team.sh

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

"$SCRIPT_DIR/orchestra.sh" start \
  --lead "You are the architect. Your job:
1. Design the data model, API routes, and middleware structure
2. Write the design to .orchestra/task.md so other agents can reference it
3. Create the base files and interfaces
4. Coordinate the team via status updates" \
  --agent "You are the backend implementer. Your job:
1. Wait for the architect's design in .orchestra/task.md
2. Implement the API endpoints following the design
3. Update your status file with which files you're editing
4. Commit working code to your branch frequently" \
  --agent "You are the test engineer. Your job:
1. Monitor agent-1's progress via .orchestra/status/agent-1.md
2. Write integration tests for each endpoint as it's implemented
3. Run tests to verify correctness
4. Report any issues via messages to the relevant agent"
