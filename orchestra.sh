#!/bin/bash
# ============================================================================
# orchestra.sh — Run multiple Claude Code agents in parallel via tmux
# https://github.com/lucasrosati/claude-maestro
#
# Usage:
#   ./orchestra.sh start [options]    Start a team of agents
#   ./orchestra.sh stop               Tear down session + worktrees
#   ./orchestra.sh status             Show agent statuses
#   ./orchestra.sh msg <agent> <msg>  Send a message to an agent
#   ./orchestra.sh broadcast <msg>    Send a message to all agents
#   ./orchestra.sh collect            Merge all agent branches into main
#   ./orchestra.sh help               Show usage
#
# Requirements: tmux, git, claude (Claude Code CLI)
# ============================================================================

set -euo pipefail

SESSION="orchestra"
ORCHESTRA_DIR=".orchestra"
WORKTREE_DIR=".worktrees"
DEFAULT_AGENTS=4
DEFAULT_NAMES=("lead" "agent-1" "agent-2" "agent-3")
DASHBOARD_REFRESH=5

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# ============================================================================
# Helpers
# ============================================================================

log_info()  { echo -e "${BLUE}[orchestra]${NC} $*"; }
log_ok()    { echo -e "${GREEN}[orchestra]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[orchestra]${NC} $*"; }
log_error() { echo -e "${RED}[orchestra]${NC} $*" >&2; }

check_deps() {
  local missing=()
  for cmd in tmux git claude; do
    if ! command -v "$cmd" &>/dev/null; then
      missing+=("$cmd")
    fi
  done
  if [ ${#missing[@]} -gt 0 ]; then
    log_error "Missing dependencies: ${missing[*]}"
    log_error "Install them before running orchestra.sh"
    exit 1
  fi
}

get_project_root() {
  git rev-parse --show-toplevel 2>/dev/null || pwd
}

attach_or_switch() {
  if [ -n "${TMUX:-}" ]; then
    tmux switch-client -t "$SESSION"
  else
    tmux attach -t "$SESSION"
  fi
}

# ============================================================================
# START — Create tmux session with N agents
# ============================================================================

cmd_start() {
  local num_agents=$DEFAULT_AGENTS
  local task=""
  local agent_names=()
  local agent_prompts=()
  local use_worktrees=true
  local use_dashboard=true
  local model=""

  # Parse arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --agents|-n)
        num_agents="$2"; shift 2 ;;
      --task|-t)
        task="$2"; shift 2 ;;
      --name)
        agent_names+=("$2"); shift 2 ;;
      --lead)
        agent_names[0]="lead"
        agent_prompts[0]="$2"; shift 2 ;;
      --agent)
        local idx=${#agent_names[@]}
        agent_names+=("agent-$idx")
        agent_prompts+=("$2"); shift 2 ;;
      --no-worktrees)
        use_worktrees=false; shift ;;
      --no-dashboard)
        use_dashboard=false; shift ;;
      --model)
        model="$2"; shift 2 ;;
      *)
        log_error "Unknown option: $1"
        cmd_help; exit 1 ;;
    esac
  done

  # Check if session already exists
  if tmux has-session -t "$SESSION" 2>/dev/null; then
    log_warn "Session '$SESSION' already exists. Attaching..."
    attach_or_switch
    return 0
  fi

  check_deps

  local project_root
  project_root=$(get_project_root)
  local main_branch
  main_branch=$(git -C "$project_root" symbolic-ref --short HEAD 2>/dev/null || echo "main")

  # Fill default names if not specified
  if [ ${#agent_names[@]} -eq 0 ]; then
    for i in $(seq 0 $((num_agents - 1))); do
      agent_names+=("${DEFAULT_NAMES[$i]:-agent-$i}")
    done
  else
    num_agents=${#agent_names[@]}
  fi

  log_info "Starting orchestra with $num_agents agents..."

  # ---- Create coordination directory ----
  mkdir -p "$project_root/$ORCHESTRA_DIR/messages"
  mkdir -p "$project_root/$ORCHESTRA_DIR/status"

  # Write task file
  if [ -n "$task" ]; then
    cat > "$project_root/$ORCHESTRA_DIR/task.md" << EOF
# Team Task

$task

## Agents
$(for name in "${agent_names[@]}"; do echo "- $name"; done)

## Started
$(date '+%Y-%m-%d %H:%M:%S')
EOF
  fi

  # Initialize status files and CLAUDE.md for coordination
  for name in "${agent_names[@]}"; do
    cat > "$project_root/$ORCHESTRA_DIR/status/$name.md" << EOF
# $name — Session Diary

Status: idle
Task: —
Branch: $name/working
Files: —
Started: —
Notes: —
EOF
  done

  # Write coordination instructions
  cat > "$project_root/$ORCHESTRA_DIR/COORDINATION.md" << 'EOF'
# Orchestra Coordination Protocol

You are one of several Claude Code agents working in parallel on the same project.
Your coordination directory is `.orchestra/`.

## Rules

### 1. Read before you start
Before beginning ANY task, read ALL files in `.orchestra/status/` to see what
other agents are working on and which files they have claimed.

### 2. Declare your work
Update `.orchestra/status/<your-name>.md` with:
- Status: working
- Task: what you're doing
- Files: which files you're editing (this acts as a lock)
- Branch: your git branch name

### 3. File locking (mutual exclusion)
**If another agent listed a file in their "Files" field, DO NOT edit that file.**
Wait, or write a note in your status file requesting coordination.

### 4. Check messages
Periodically check `.orchestra/messages/` for messages addressed to you.
Files named `*-to-<your-name>.md` are for you. Read and act on them.
Files named `broadcast.md` are for everyone.

### 5. Finish cleanly
When done, update your status to "done" and list what you accomplished.

### 6. Git discipline
- Work on your own branch: `<your-name>/description`
- Never commit directly to the main branch
- Never merge other agents' branches
EOF

  # ---- Create git worktrees ----
  if $use_worktrees; then
    mkdir -p "$project_root/$WORKTREE_DIR"
    for name in "${agent_names[@]}"; do
      local worktree_path="$project_root/$WORKTREE_DIR/$name"
      local branch_name="$name/working"

      if [ -d "$worktree_path" ]; then
        log_warn "Worktree for $name already exists, reusing..."
        continue
      fi

      # Create branch if it doesn't exist
      if ! git -C "$project_root" show-ref --verify --quiet "refs/heads/$branch_name" 2>/dev/null; then
        git -C "$project_root" branch "$branch_name" "$main_branch" 2>/dev/null || true
      fi

      git -C "$project_root" worktree add "$worktree_path" "$branch_name" 2>/dev/null || {
        log_warn "Could not create worktree for $name (branch may already be checked out)"
        # Fallback: create worktree from detached HEAD
        git -C "$project_root" worktree add --detach "$worktree_path" "$main_branch" 2>/dev/null || true
      }

      # Copy coordination dir into worktree
      if [ -d "$worktree_path" ]; then
        cp -r "$project_root/$ORCHESTRA_DIR" "$worktree_path/$ORCHESTRA_DIR" 2>/dev/null || true
      fi
    done
    log_ok "Git worktrees created in $WORKTREE_DIR/"
  fi

  # ---- Create tmux session ----
  local first_agent_dir="$project_root"
  if $use_worktrees && [ -d "$project_root/$WORKTREE_DIR/${agent_names[0]}" ]; then
    first_agent_dir="$project_root/$WORKTREE_DIR/${agent_names[0]}"
  fi

  tmux new-session -d -s "$SESSION" -c "$first_agent_dir"
  FIRST_WIN=$(tmux list-windows -t "$SESSION" -F "#{window_index}" | head -1)

  # Create panes based on agent count
  local total_panes=$num_agents
  if $use_dashboard; then
    total_panes=$((num_agents + 1))
  fi

  # Split to create the right number of panes
  for i in $(seq 1 $((total_panes - 1))); do
    if [ $((i % 2)) -eq 1 ]; then
      tmux split-window -h -t "$SESSION:$FIRST_WIN" -c "$project_root"
    else
      tmux split-window -v -t "$SESSION:$FIRST_WIN" -c "$project_root"
    fi
  done

  tmux select-layout -t "$SESSION:$FIRST_WIN" tiled

  # ---- Launch Claude Code in each agent pane ----
  local panes
  panes=($(tmux list-panes -t "$SESSION:$FIRST_WIN" -F "#{pane_index}"))

  for i in $(seq 0 $((num_agents - 1))); do
    local name="${agent_names[$i]}"
    local pane="${panes[$i]}"
    local agent_dir="$project_root"

    if $use_worktrees && [ -d "$project_root/$WORKTREE_DIR/$name" ]; then
      agent_dir="$project_root/$WORKTREE_DIR/$name"
    fi

    # Build claude command
    local claude_cmd="cd '$agent_dir' && claude --resume --name $name"
    if [ -n "$model" ]; then
      claude_cmd="cd '$agent_dir' && claude --resume --name $name --model $model"
    fi

    tmux send-keys -t "$SESSION:$FIRST_WIN.$pane" "$claude_cmd" Enter

    # If there's a specific prompt for this agent, send it after a delay
    if [ -n "${agent_prompts[$i]:-}" ]; then
      # Give Claude Code time to start
      (sleep 3 && tmux send-keys -t "$SESSION:$FIRST_WIN.$pane" "${agent_prompts[$i]}" Enter) &
    fi
  done

  # ---- Dashboard pane (optional) ----
  if $use_dashboard && [ ${#panes[@]} -gt $num_agents ]; then
    local dash_pane="${panes[$num_agents]}"
    tmux send-keys -t "$SESSION:$FIRST_WIN.$dash_pane" \
      "watch -n $DASHBOARD_REFRESH -c 'echo \"=== Orchestra Dashboard ===\"; echo; for f in $project_root/$ORCHESTRA_DIR/status/*.md; do echo \"--- \$(basename \$f .md) ---\"; cat \$f 2>/dev/null; echo; done; echo \"=== Messages ===\"; ls -lt $project_root/$ORCHESTRA_DIR/messages/ 2>/dev/null | head -5'" Enter
  fi

  log_ok "Orchestra started with $num_agents agents."
  log_info "Agents: ${agent_names[*]}"
  if [ -n "$task" ]; then
    log_info "Task: $task"
  fi

  attach_or_switch
}

# ============================================================================
# STOP — Tear down session and clean up worktrees
# ============================================================================

cmd_stop() {
  local project_root
  project_root=$(get_project_root)
  local clean_worktrees=true

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep-worktrees) clean_worktrees=false; shift ;;
      *) shift ;;
    esac
  done

  # Kill tmux session
  if tmux has-session -t "$SESSION" 2>/dev/null; then
    tmux kill-session -t "$SESSION"
    log_ok "Tmux session '$SESSION' terminated."
  else
    log_warn "No active session found."
  fi

  # Clean up worktrees
  if $clean_worktrees && [ -d "$project_root/$WORKTREE_DIR" ]; then
    log_info "Removing git worktrees..."
    for dir in "$project_root/$WORKTREE_DIR"/*/; do
      if [ -d "$dir" ]; then
        local name
        name=$(basename "$dir")
        git -C "$project_root" worktree remove --force "$dir" 2>/dev/null || {
          log_warn "Could not remove worktree $name cleanly, forcing removal..."
          rm -rf "$dir"
          git -C "$project_root" worktree prune 2>/dev/null || true
        }
      fi
    done
    rmdir "$project_root/$WORKTREE_DIR" 2>/dev/null || true
    log_ok "Worktrees cleaned up."
  fi

  log_ok "Orchestra stopped."
}

# ============================================================================
# STATUS — Show all agent statuses
# ============================================================================

cmd_status() {
  local project_root
  project_root=$(get_project_root)
  local status_dir="$project_root/$ORCHESTRA_DIR/status"

  if [ ! -d "$status_dir" ]; then
    log_error "No orchestra directory found. Run 'orchestra.sh start' first."
    exit 1
  fi

  echo ""
  echo -e "${CYAN}═══════════════════════════════════════${NC}"
  echo -e "${CYAN}         Orchestra Status${NC}"
  echo -e "${CYAN}═══════════════════════════════════════${NC}"
  echo ""

  for f in "$status_dir"/*.md; do
    if [ -f "$f" ]; then
      local name
      name=$(basename "$f" .md)
      local status
      status=$(grep "^Status:" "$f" 2>/dev/null | cut -d: -f2 | xargs || echo "unknown")

      local color=$NC
      case "$status" in
        idle)    color=$YELLOW ;;
        working) color=$GREEN ;;
        done)    color=$BLUE ;;
        *)       color=$RED ;;
      esac

      echo -e "  ${color}●${NC} ${name}"
      grep -E "^(Status|Task|Branch|Files):" "$f" 2>/dev/null | sed 's/^/    /'
      echo ""
    fi
  done

  # Show recent messages
  local msg_dir="$project_root/$ORCHESTRA_DIR/messages"
  if [ -d "$msg_dir" ] && [ "$(ls -A "$msg_dir" 2>/dev/null)" ]; then
    echo -e "${CYAN}── Recent Messages ──${NC}"
    ls -lt "$msg_dir"/*.md 2>/dev/null | head -5 | while read -r line; do
      echo "  $line"
    done
    echo ""
  fi

  # Show tmux session status
  if tmux has-session -t "$SESSION" 2>/dev/null; then
    local pane_count
    pane_count=$(tmux list-panes -t "$SESSION" 2>/dev/null | wc -l | xargs)
    echo -e "  ${GREEN}tmux session active${NC} ($pane_count panes)"
  else
    echo -e "  ${RED}tmux session not running${NC}"
  fi
  echo ""
}

# ============================================================================
# MSG — Send a message to a specific agent
# ============================================================================

cmd_msg() {
  if [ $# -lt 2 ]; then
    log_error "Usage: orchestra.sh msg <agent-name> <message>"
    exit 1
  fi

  local target="$1"; shift
  local message="$*"
  local project_root
  project_root=$(get_project_root)
  local msg_dir="$project_root/$ORCHESTRA_DIR/messages"
  local timestamp
  timestamp=$(date '+%Y-%m-%d_%H-%M-%S')

  mkdir -p "$msg_dir"

  local msg_file="$msg_dir/${timestamp}-to-${target}.md"
  cat > "$msg_file" << EOF
# Message to $target

**From:** user
**Time:** $(date '+%Y-%m-%d %H:%M:%S')

$message
EOF

  log_ok "Message sent to $target"
}

# ============================================================================
# BROADCAST — Send a message to all agents
# ============================================================================

cmd_broadcast() {
  if [ $# -lt 1 ]; then
    log_error "Usage: orchestra.sh broadcast <message>"
    exit 1
  fi

  local message="$*"
  local project_root
  project_root=$(get_project_root)
  local msg_dir="$project_root/$ORCHESTRA_DIR/messages"
  local timestamp
  timestamp=$(date '+%Y-%m-%d_%H-%M-%S')

  mkdir -p "$msg_dir"

  local msg_file="$msg_dir/${timestamp}-broadcast.md"
  cat > "$msg_file" << EOF
# Broadcast Message

**From:** user
**Time:** $(date '+%Y-%m-%d %H:%M:%S')
**To:** all agents

$message
EOF

  log_ok "Broadcast sent to all agents"
}

# ============================================================================
# COLLECT — Merge all agent branches into main
# ============================================================================

cmd_collect() {
  local project_root
  project_root=$(get_project_root)
  local main_branch
  main_branch=$(git -C "$project_root" symbolic-ref --short HEAD 2>/dev/null || echo "main")
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) dry_run=true; shift ;;
      *) shift ;;
    esac
  done

  log_info "Collecting agent branches into $main_branch..."
  echo ""

  # Find agent branches
  local branches
  branches=$(git -C "$project_root" branch --list "*/working" --list "*/feat-*" --list "*/fix-*" --list "*/refactor-*" 2>/dev/null | sed 's/^[ *]*//')

  if [ -z "$branches" ]; then
    log_warn "No agent branches found."
    return 0
  fi

  for branch in $branches; do
    local agent_name
    agent_name=$(echo "$branch" | cut -d/ -f1)
    local commit_count
    commit_count=$(git -C "$project_root" rev-list "$main_branch..$branch" --count 2>/dev/null || echo "0")

    if [ "$commit_count" -eq 0 ]; then
      echo -e "  ${YELLOW}⊘${NC} $branch — no commits (skipping)"
      continue
    fi

    echo -e "  ${GREEN}●${NC} $branch — $commit_count commit(s)"

    if ! $dry_run; then
      # Ensure we're on main
      git -C "$project_root" checkout "$main_branch" 2>/dev/null

      # Try merge
      if git -C "$project_root" merge --no-ff "$branch" -m "Merge $branch (orchestra collect)" 2>/dev/null; then
        echo -e "    ${GREEN}✓${NC} Merged successfully"
      else
        echo -e "    ${RED}✗${NC} Merge conflict — resolve manually"
        git -C "$project_root" merge --abort 2>/dev/null || true
      fi
    fi
  done

  echo ""
  if $dry_run; then
    log_info "(dry run — no merges performed)"
  else
    log_ok "Collection complete."
  fi
}

# ============================================================================
# HELP
# ============================================================================

cmd_help() {
  cat << 'EOF'

  ╔══════════════════════════════════════════════════════════╗
  ║               orchestra.sh — Claude Maestro             ║
  ╚══════════════════════════════════════════════════════════╝

  Run multiple Claude Code agents in parallel via tmux.

  COMMANDS

    start [options]         Start a team of agents
    stop [--keep-worktrees] Tear down session and worktrees
    status                  Show agent statuses
    msg <agent> <message>   Send a message to an agent
    broadcast <message>     Send a message to all agents
    collect [--dry-run]     Merge all agent branches into main
    help                    Show this help

  START OPTIONS

    --agents, -n <N>        Number of agents (default: 4)
    --task, -t <desc>       Shared task description
    --name <name>           Add a named agent (repeat for multiple)
    --lead <prompt>         Set the lead agent with an initial prompt
    --agent <prompt>        Add an agent with an initial prompt
    --no-worktrees          Skip git worktree creation (shared filesystem)
    --no-dashboard          Skip the dashboard pane
    --model <model>         Claude model for all agents

  EXAMPLES

    # Start 4 agents (default)
    ./orchestra.sh start

    # Start 2 agents with a task
    ./orchestra.sh start -n 2 -t "Build a REST API"

    # Start with named roles
    ./orchestra.sh start \
      --lead "Design the API architecture" \
      --agent "Implement the endpoints" \
      --agent "Write integration tests"

    # Send a message to an agent
    ./orchestra.sh msg agent-1 "Use JWT for auth, not sessions"

    # Broadcast to all
    ./orchestra.sh broadcast "Stop and review before merging"

    # Preview what would be merged
    ./orchestra.sh collect --dry-run

    # Tear down everything
    ./orchestra.sh stop

EOF
}

# ============================================================================
# Main dispatcher
# ============================================================================

main() {
  local command="${1:-help}"
  shift 2>/dev/null || true

  case "$command" in
    start)     cmd_start "$@" ;;
    stop)      cmd_stop "$@" ;;
    status)    cmd_status "$@" ;;
    msg)       cmd_msg "$@" ;;
    broadcast) cmd_broadcast "$@" ;;
    collect)   cmd_collect "$@" ;;
    help|--help|-h) cmd_help ;;
    *)
      log_error "Unknown command: $command"
      cmd_help
      exit 1
      ;;
  esac
}

main "$@"
