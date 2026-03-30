# SimpleMergeBot 🤖

A streamlined PR auto-approval and merge bot for macOS that runs every 10 minutes via LaunchAgent.

## Features

✅ **Auto-approve PRs** requesting your review
✅ **Auto-merge** approved PRs with retry logic
✅ **Two-pass strategy** (approve → wait for CI → retry merge)
✅ **Roster validation** (only process PRs from team members)
✅ **One-file policy** (enforce single-file changes in squad directory)
✅ **macOS notifications** for all actions
✅ **Runs every 10 minutes** automatically

## Requirements

- macOS
- [GitHub CLI](https://cli.github.com/) (`brew install gh`)
- [jq](https://stedolan.github.io/jq/) (`brew install jq`)
- [terminal-notifier](https://github.com/julienXX/terminal-notifier) (`brew install terminal-notifier`)

## Installation

### 1. Install dependencies

```bash
brew install gh jq terminal-notifier
```

### 2. Authenticate GitHub CLI

```bash
gh auth login
```

### 3. Run the installer

```bash
cd simple-mergebot
chmod +x install.sh
./install.sh
```

### 4. Configure your repository

Edit the plist file to set your repository details:

```bash
nano ~/Library/LaunchAgents/com.simple.mergebot.plist
```

Update these values:
- `REPO_URL`: Your repository URL (e.g., `https://github.com/owner/repo`)
- `OWNER`: Repository owner
- `REPO`: Repository name
- `TARGET_BASE`: Base branch (default: `main`)
- `SQUAD_DIR`: Directory path for team files (e.g., `squadPRs/Zarin`)

### 5. Configure team roster

Edit the roster file to add your team members:

```bash
nano ~/.config/simple-mergebot/roster.txt
```

Format: `GitHubUsername|Display Name|FileName` (one per line)

Example:
```
john-doe|John Doe|JohnDoePR
jane-smith|Jane Smith|JaneSmithPR
bob-jones|Bob Jones|BobJonesPR
```

**Important:** The `FileName` should match the file each person modifies in your `SQUAD_DIR`.

### 6. Reload the LaunchAgent

```bash
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.simple.mergebot.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.simple.mergebot.plist
```

## How It Works

### Every 10 minutes:

1. **Pass 1: Approve & Merge**
   - Finds PRs requesting your review (`user-review-requested:@me`)
   - **Validates author is on roster** (if enabled)
   - **Validates one-file policy** (if enabled):
     - PR must change exactly 1 file
     - File must be in `SQUAD_DIR/AuthorFileName`
     - Base branch must match `TARGET_BASE`
   - Auto-approves with "LGTM! Auto-approved by SimpleMergeBot"
   - Attempts immediate merge
   - Sends macOS notification for each action

2. **Wait 5 seconds** for CI checks to complete

3. **Pass 2: Retry Merges**
   - Finds PRs you already approved (`reviewed-by:@me`)
   - **Re-validates roster and one-file policy**
   - Retries merge with exponential backoff (3 attempts, 6s delay)
   - Sends notification on successful merge

4. **Summary notification** with total approvals and merges

## Configuration

All settings are in the plist file (`~/Library/LaunchAgents/com.simple.mergebot.plist`):

| Variable | Default | Description |
|----------|---------|-------------|
| `REPO_URL` | - | Repository URL |
| `OWNER` | - | Repository owner |
| `REPO` | - | Repository name |
| `TARGET_BASE` | `main` | Base branch |
| `SECOND_PASS_DELAY` | `5` | Seconds to wait between passes |
| `MERGE_RETRY_MAX` | `3` | Max merge retry attempts |
| `MERGE_RETRY_DELAY` | `6` | Seconds between retries |
| `APP_BRAND_NAME` | `SimpleMergeBot` | Notification title |
| `ROSTER_FILE` | `~/.config/simple-mergebot/roster.txt` | Path to team roster |
| `SQUAD_DIR` | `squadPRs/YourName` | Directory for team files |
| `ENABLE_ROSTER_CHECK` | `1` | Enable roster validation (0=off, 1=on) |
| `ENABLE_ONE_FILE_CHECK` | `1` | Enable one-file policy (0=off, 1=on) |

## Usage

### View logs

```bash
# Stdout
tail -f ~/Library/Logs/simple-mergebot/simple-mergebot.out.log

# Stderr
tail -f ~/Library/Logs/simple-mergebot/simple-mergebot.err.log
```

### Run manually (don't wait 10 minutes)

```bash
launchctl kickstart -k gui/$(id -u)/com.simple.mergebot
```

### Check status

```bash
launchctl print gui/$(id -u)/com.simple.mergebot
```

### Stop the bot

```bash
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.simple.mergebot.plist
```

### Start the bot

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.simple.mergebot.plist
```

## Uninstall

```bash
# Stop and remove LaunchAgent
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.simple.mergebot.plist
rm ~/Library/LaunchAgents/com.simple.mergebot.plist

# Remove script
rm ~/bin/simple-mergebot.sh

# Remove logs (optional)
rm -rf ~/Library/Logs/simple-mergebot
```

## Troubleshooting

### Bot not running

Check if it's loaded:
```bash
launchctl list | grep simple.mergebot
```

### No notifications

Ensure terminal-notifier is installed:
```bash
brew install terminal-notifier
```

### GitHub authentication issues

Re-authenticate:
```bash
gh auth login
```

### Check logs for errors

```bash
tail -n 100 ~/Library/Logs/simple-mergebot/simple-mergebot.err.log
```

## Validation Features

### Roster Validation

The bot checks if PR authors are on your team roster before processing.

**Two ways to configure the roster:**

1. **External file** (recommended):
   - Edit `~/.config/simple-mergebot/roster.txt`
   - Add team members: `GitHubUsername|Display Name|FileName`
   - Can update without touching the script

2. **Hardcoded in script**:
   - Edit the `herd_the_cats()` function in `simple-mergebot.sh`
   - Used as fallback if roster file doesn't exist
   - Simpler for small, stable teams

**Disable:** Set `ENABLE_ROSTER_CHECK=0` in the plist to skip roster checks.

### One-File Policy

Enforces that PRs modify exactly one file in the correct location.

**Rules:**
- PR must change exactly 1 file
- File must be in `SQUAD_DIR/AuthorFileName`
- Base branch must match `TARGET_BASE`
- Author must be in roster with matching `FileName`

**Example:**
- Roster entry: `john-doe|John Doe|JohnDoePR`
- Squad dir: `squadPRs/Zarin`
- Valid PR: Changes only `squadPRs/Zarin/JohnDoePR`

**Disable:** Set `ENABLE_ONE_FILE_CHECK=0` in the plist to skip this validation.

## Differences from Original MergeBot

This is a streamlined version with essential features:

**Included:**
- ✅ 10-minute interval execution
- ✅ Two-pass approval/merge strategy
- ✅ Retry logic with delays
- ✅ macOS notifications
- ✅ Roster validation
- ✅ One-file policy checks

**Removed:**
- ❌ Slack integration
- ❌ Randomized approval messages
- ❌ Daily summary reports
- ❌ Shuffle-bag algorithm
- ❌ Time-based posting windows

## License

MIT
