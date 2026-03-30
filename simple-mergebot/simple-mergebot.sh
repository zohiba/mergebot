#!/usr/bin/env bash
set -euo pipefail

#
# Script: simple-mergebot.sh
#
# Purpose:
#     Simplified PR auto-approval and merge bot with core features:
#     - Find PRs requesting your review
#     - Validate and approve them
#     - Attempt immediate merge
#     - Wait 5 seconds for CI checks
#     - Retry merging previously approved PRs
#     - Send macOS notifications for actions
#

# ─────────────────────────────────────────────────────────────────────────────
# Configuration
# ─────────────────────────────────────────────────────────────────────────────

# Repository settings (customize these)
REPO_URL="${REPO_URL:-https://github.com/owner/repo}"
GHE_HOST="${GHE_HOST:-github.com}"
OWNER_REPO="${OWNER_REPO:-owner/repo}"
OWNER="${OWNER:-${OWNER_REPO%%/*}}"
REPO="${REPO:-${OWNER_REPO##*/}}"
TARGET_BASE="${TARGET_BASE:-main}"

# Timing settings
SECOND_PASS_DELAY="${SECOND_PASS_DELAY:-5}"
MERGE_RETRY_MAX="${MERGE_RETRY_MAX:-3}"
MERGE_RETRY_DELAY="${MERGE_RETRY_DELAY:-6}"

# Branding
APP_BRAND_NAME="${APP_BRAND_NAME:-SimpleMergeBot}"

# Team roster and validation settings
ROSTER_FILE="${ROSTER_FILE:-$HOME/.config/simple-mergebot/roster.txt}"
SQUAD_DIR="${SQUAD_DIR:-squadPRs/YourName}"
ENABLE_ROSTER_CHECK="${ENABLE_ROSTER_CHECK:-1}"
ENABLE_ONE_FILE_CHECK="${ENABLE_ONE_FILE_CHECK:-1}"

# Counters
TOTAL_APPROVALS=0
TOTAL_MERGES=0

# ─────────────────────────────────────────────────────────────────────────────
# Logging helpers
# ─────────────────────────────────────────────────────────────────────────────

NC=$'\033[0m'; BLUE=$'\033[34m'; CYAN=$'\033[36m'
GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RED=$'\033[31m'

ts() { date "+%Y-%m-%d %H:%M:%S"; }
log() { printf "%s %b%s%b %s\n" "$(ts)" "$2" "$1" "$NC" "${3:-}"; }

INFO() { log "[INFO]"  "$BLUE"   "$*"; }
STEP() { log "[STEP]"  "$CYAN"   "$*"; }
OK()   { log "[OK]"    "$GREEN"  "$*"; }
WARN() { log "[WARN]"  "$YELLOW" "$*"; }
ERR()  { log "[ERROR]" "$RED"    "$*"; }

# ─────────────────────────────────────────────────────────────────────────────
# macOS Notification
# ─────────────────────────────────────────────────────────────────────────────

send_notification() {
    local title="${1:-Done}"
    local message="${2:-}"
    
    # Check if terminal-notifier is available
    command -v terminal-notifier >/dev/null 2>&1 || return 0
    
    local args=(
        -title    "${APP_BRAND_NAME}"
        -message  "${title}"
        -group    "com.simple.mergebot"
        -sound    "Glass"
    )
    
    if [[ -n "$message" ]]; then
        args+=( -subtitle "${message}" )
    fi
    
    terminal-notifier "${args[@]}" >/dev/null 2>&1 || true
}

# ─────────────────────────────────────────────────────────────────────────────
# Roster and validation helpers
# ─────────────────────────────────────────────────────────────────────────────

#
# herd_the_cats: return hardcoded team roster (username|Display Name|FileName)
#
# Purpose:
#     Provide a fallback roster when external file is not available.
#     Edit this function to add/remove team members.
#
# Format: username|Display Name|FileName (one per line)
#
herd_the_cats() {
    cat <<'EOF'
Yemi-Kelani|Yemi Kelani|YemiKelaniPR
Zarin-Ohiba|Zarin Ohiba|ZarinOhibaPR
EOF
}

#
# load_roster: read roster from file OR hardcoded function
#
# Purpose:
#     Try to load from external file first, fall back to herd_the_cats() if file missing.
#
# Format: username|Display Name|FileName (one per line)
# Example: john-doe|John Doe|JohnDoePR
#
load_roster() {
    # Try external file first
    if [[ -f "$ROSTER_FILE" ]]; then
        cat "$ROSTER_FILE" | grep -v '^#' | grep -v '^[[:space:]]*$'
        return 0
    fi
    
    # Fall back to hardcoded roster
    INFO "Roster file not found, using hardcoded roster from herd_the_cats()"
    herd_the_cats
}

#
# is_user_on_roster: check if a GitHub username is in the roster
#
# Params:
#     $1 - GitHub username
#
# Returns:
#     0 if user is on roster, 1 otherwise
#
is_user_on_roster() {
    local username="$1"
    
    if [[ "$ENABLE_ROSTER_CHECK" != "1" ]]; then
        return 0  # Roster check disabled
    fi
    
    if ! load_roster >/dev/null 2>&1; then
        WARN "Roster check enabled but roster file missing - allowing all users"
        return 0
    fi
    
    if load_roster | grep -qE "^${username}\|"; then
        return 0
    else
        return 1
    fi
}

#
# get_user_expected_file: get the expected filename for a user from roster
#
# Params:
#     $1 - GitHub username
#
# Output:
#     Expected filename (e.g., "JohnDoePR") or empty if not found
#
get_user_expected_file() {
    local username="$1"
    load_roster 2>/dev/null | grep -E "^${username}\|" | cut -d'|' -f3 || echo ""
}

#
# validate_one_file_policy: ensure PR touches exactly one file in the correct location
#
# Params:
#     $1 - PR number
#     $2 - PR author username
#
# Returns:
#     0 if validation passes, 1 otherwise
#
validate_one_file_policy() {
    local pr_number="$1"
    local author="$2"
    
    if [[ "$ENABLE_ONE_FILE_CHECK" != "1" ]]; then
        return 0  # One-file check disabled
    fi
    
    INFO "Validating one-file policy for PR #${pr_number}..."
    
    # Get PR metadata (use -R with full hostname/owner/repo format for GHE)
    local meta changed_files base_branch pr_files
    meta="$(gh pr view "${pr_number}" -R "${GHE_HOST}/${OWNER}/${REPO}" --json changedFiles,files,baseRefName 2>&1)"
    
    if [[ $? -ne 0 ]]; then
        ERR "Failed to get PR metadata: $meta"
        return 1
    fi
    
    changed_files="$(echo "$meta" | jq -r '.changedFiles')"
    base_branch="$(echo "$meta" | jq -r '.baseRefName')"
    
    # Check base branch
    if [[ "$base_branch" != "$TARGET_BASE" ]]; then
        WARN "PR #${pr_number}: base branch is '${base_branch}', expected '${TARGET_BASE}'"
        return 1
    fi
    
    # Check file count
    if [[ "$changed_files" != "1" ]]; then
        WARN "PR #${pr_number}: changes ${changed_files} files, policy requires exactly 1"
        return 1
    fi
    
    # Get the changed file path
    local pr_file
    pr_file="$(echo "$meta" | jq -r '.files[0].path')"
    
    # Get expected file from roster
    local expected_file expected_path
    expected_file="$(get_user_expected_file "$author")"
    
    if [[ -z "$expected_file" ]]; then
        WARN "PR #${pr_number}: no expected file found for @${author} in roster"
        return 1
    fi
    
    expected_path="${SQUAD_DIR}/${expected_file}"
    
    # Validate file path
    if [[ "$pr_file" != "$expected_path" ]]; then
        WARN "PR #${pr_number}: expected '${expected_path}', got '${pr_file}'"
        return 1
    fi
    
    OK "PR #${pr_number}: one-file policy validated ✓"
    return 0
}

# ─────────────────────────────────────────────────────────────────────────────
# GitHub API helpers
# ─────────────────────────────────────────────────────────────────────────────

get_current_user() {
    gh api --hostname "${GHE_HOST}" user --jq '.login'
}

approve_pr() {
    local pr_number="$1"
    local message="${2:-LGTM! Auto-approved.}"
    
    INFO "Approving PR #${pr_number}..."
    
    gh pr review "${pr_number}" \
        -R "${GHE_HOST}/${OWNER}/${REPO}" \
        --approve \
        --body "${message}" 2>&1
}

merge_pr() {
    local pr_number="$1"
    
    INFO "Attempting to merge PR #${pr_number}..."
    
    gh pr merge "${pr_number}" \
        -R "${GHE_HOST}/${OWNER}/${REPO}" \
        --squash \
        --auto=false \
        --delete-branch=false 2>&1
}

merge_pr_with_retry() {
    local pr_number="$1"
    local attempt=1
    
    while (( attempt <= MERGE_RETRY_MAX )); do
        INFO "Merge attempt ${attempt}/${MERGE_RETRY_MAX} for PR #${pr_number}..."
        
        if merge_pr "${pr_number}"; then
            OK "Successfully merged PR #${pr_number}"
            return 0
        fi
        
        if (( attempt < MERGE_RETRY_MAX )); then
            WARN "Merge failed, waiting ${MERGE_RETRY_DELAY}s before retry..."
            sleep "${MERGE_RETRY_DELAY}"
        fi
        
        ((attempt++))
    done
    
    ERR "Failed to merge PR #${pr_number} after ${MERGE_RETRY_MAX} attempts"
    return 1
}

# ─────────────────────────────────────────────────────────────────────────────
# Pass 1: Find and approve PRs requesting review
# ─────────────────────────────────────────────────────────────────────────────

pass_one_approve_and_merge() {
    local reviewer
    reviewer="$(get_current_user)"
    
    STEP "Pass 1: Finding PRs requesting review from ${reviewer}..."
    
    local prs
    prs="$(
        gh api --hostname "${GHE_HOST}" \
            -X GET "search/issues" \
            -f q="repo:${OWNER}/${REPO} is:pr is:open user-review-requested:${reviewer}" \
            --paginate \
            --jq '.items[] | [.number, .html_url, .title, .user.login] | @tsv'
    )"
    
    if [[ -z "${prs}" ]]; then
        INFO "No PRs requesting review found."
        return 0
    fi
    
    local count
    count="$(printf "%s\n" "${prs}" | wc -l | tr -d ' ')"
    OK "Found ${count} PR(s) requesting review"
    
    local approved=0
    local merged=0
    
    while IFS=$'\t' read -r num url title author || [[ -n "${num:-}" ]]; do
        [[ -z "${num:-}" ]] && continue
        
        INFO "Processing PR #${num}: «${title}» by @${author}"
        INFO "URL: ${url}"
        
        # Validate roster
        if ! is_user_on_roster "${author}"; then
            WARN "PR #${num}: @${author} is not on the roster - skipping"
            continue
        fi
        
        # Validate one-file policy
        if ! validate_one_file_policy "${num}" "${author}"; then
            WARN "PR #${num}: failed one-file policy validation - skipping"
            continue
        fi
        
        # Approve the PR
        if approve_pr "${num}" "LGTM! Auto-approved by ${APP_BRAND_NAME}"; then
            ((approved++))
            ((TOTAL_APPROVALS++))
            OK "Approved PR #${num}"
            
            send_notification \
                "Approved PR #${num} ✅" \
                "«${title}» by @${author}"
            
            # Try immediate merge
            if merge_pr "${num}"; then
                ((merged++))
                ((TOTAL_MERGES++))
                OK "Merged PR #${num} immediately"
                
                send_notification \
                    "Merged PR #${num} 🎉" \
                    "«${title}» by @${author}"
            else
                WARN "PR #${num} not ready for merge yet, will retry in Pass 2"
            fi
        else
            ERR "Failed to approve PR #${num}"
        fi
        
    done <<< "${prs}"
    
    OK "Pass 1 complete: Approved ${approved}, Merged ${merged}"
}

# ─────────────────────────────────────────────────────────────────────────────
# Pass 2: Retry merging previously approved PRs
# ─────────────────────────────────────────────────────────────────────────────

pass_two_retry_merges() {
    local reviewer
    reviewer="$(get_current_user)"
    
    STEP "Pass 2: Finding PRs already approved by ${reviewer}..."
    
    local prs
    prs="$(
        gh api --hostname "${GHE_HOST}" \
            -X GET "search/issues" \
            -f q="repo:${OWNER}/${REPO} is:pr is:open reviewed-by:${reviewer}" \
            --paginate \
            --jq '.items[] | [.number, .html_url, .title, .user.login] | @tsv'
    )"
    
    if [[ -z "${prs}" ]]; then
        INFO "No previously approved PRs found."
        return 0
    fi
    
    local count
    count="$(printf "%s\n" "${prs}" | wc -l | tr -d ' ')"
    OK "Found ${count} previously approved PR(s)"
    
    local merged=0
    
    while IFS=$'\t' read -r num url title author || [[ -n "${num:-}" ]]; do
        [[ -z "${num:-}" ]] && continue
        
        INFO "Attempting to merge PR #${num}: «${title}» by @${author}"
        
        # Validate roster
        if ! is_user_on_roster "${author}"; then
            WARN "PR #${num}: @${author} is not on the roster - skipping"
            continue
        fi
        
        # Validate one-file policy
        if ! validate_one_file_policy "${num}" "${author}"; then
            WARN "PR #${num}: failed one-file policy validation - skipping"
            continue
        fi
        
        if merge_pr_with_retry "${num}"; then
            ((merged++))
            ((TOTAL_MERGES++))
            
            send_notification \
                "Merged PR #${num} 🎉" \
                "«${title}» by @${author}"
        fi
        
    done <<< "${prs}"
    
    OK "Pass 2 complete: Merged ${merged}"
}

# ─────────────────────────────────────────────────────────────────────────────
# Main execution
# ─────────────────────────────────────────────────────────────────────────────

main() {
    # Check required tools
    if ! command -v gh >/dev/null 2>&1; then
        ERR "GitHub CLI (gh) not found. Install with: brew install gh"
        exit 1
    fi
    
    if ! command -v jq >/dev/null 2>&1; then
        ERR "jq not found. Install with: brew install jq"
        exit 1
    fi
    
    STEP "Starting ${APP_BRAND_NAME}"
    INFO "Repository: ${OWNER}/${REPO}"
    INFO "Base branch: ${TARGET_BASE}"
    INFO "Pass 2 delay: ${SECOND_PASS_DELAY}s"
    INFO "Merge retries: ${MERGE_RETRY_MAX} x ${MERGE_RETRY_DELAY}s"
    echo
    
    # Pass 1: Approve and try to merge
    pass_one_approve_and_merge
    
    # Wait for CI checks
    if [[ "${SECOND_PASS_DELAY}" -gt 0 ]]; then
        STEP "Waiting ${SECOND_PASS_DELAY}s for CI checks..."
        sleep "${SECOND_PASS_DELAY}"
    fi
    
    # Pass 2: Retry merging approved PRs
    pass_two_retry_merges
    
    # Summary
    echo
    OK "Run complete!"
    INFO "Total approvals: ${TOTAL_APPROVALS}"
    INFO "Total merges: ${TOTAL_MERGES}"
    
    # Final notification if any actions taken
    if (( TOTAL_APPROVALS > 0 || TOTAL_MERGES > 0 )); then
        send_notification \
            "Run complete ✅" \
            "${TOTAL_APPROVALS} approvals, ${TOTAL_MERGES} merges"
    fi
}

# Error trap
trap 'rc=$?; if [[ $rc -ne 0 ]]; then
    send_notification "Error occurred 💥" "Exit code: $rc"
fi' EXIT

# Run
main

# Made with Bob
