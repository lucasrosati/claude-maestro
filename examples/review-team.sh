#!/bin/bash
# Review Team Pattern
# Multiple reviewers analyze the same codebase from different angles in parallel.
# Uses --no-worktrees since reviewers are read-only (no file conflicts).
#
# Usage: bash examples/review-team.sh

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

"$SCRIPT_DIR/orchestra.sh" start --no-worktrees \
  --agent "You are a security reviewer. Perform a thorough audit:
- Check for OWASP Top 10 vulnerabilities
- Review authentication and authorization flows
- Look for hardcoded secrets, SQL injection, XSS
- Check CORS, CSP, and other security headers
- Write findings to .orchestra/status/agent-0.md" \
  --agent "You are a performance reviewer. Analyze:
- N+1 database queries
- Missing database indexes
- Memory leaks and unbounded caches
- Bundle size and lazy loading opportunities
- Unnecessary re-renders (React)
- Write findings to .orchestra/status/agent-1.md" \
  --agent "You are a test coverage reviewer. Identify:
- Critical paths without test coverage
- Edge cases not covered by existing tests
- Integration test gaps
- Write the most important missing tests
- Write findings to .orchestra/status/agent-2.md"
