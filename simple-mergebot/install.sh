#!/usr/bin/env bash
set -euo pipefail

#
# Script: install.sh
#
# Purpose:
#     Install SimpleMergeBot as a macOS LaunchAgent
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
USERNAME="$(whoami)"
HOME_DIR="$HOME"

# Paths
BIN_DIR="$HOME_DIR/bin"
LOG_DIR="$HOME_DIR/Library/Logs/simple-mergebot"
CONFIG_DIR="$HOME_DIR/.config/simple-mergebot"
LAUNCH_AGENTS_DIR="$HOME_DIR/Library/LaunchAgents"
PLIST_NAME="com.simple.mergebot.plist"

echo "=== SimpleMergeBot Installer ==="
echo
echo "This will install SimpleMergeBot to run every 10 minutes"
echo "Username: $USERNAME"
echo "Home: $HOME_DIR"
echo

# Create directories
echo "Creating directories..."
mkdir -p "$BIN_DIR"
mkdir -p "$LOG_DIR"
mkdir -p "$CONFIG_DIR"
mkdir -p "$LAUNCH_AGENTS_DIR"

# Copy script
echo "Installing script..."
cp "$SCRIPT_DIR/simple-mergebot.sh" "$BIN_DIR/simple-mergebot.sh"
chmod +x "$BIN_DIR/simple-mergebot.sh"

# Copy roster example if roster doesn't exist
if [[ ! -f "$CONFIG_DIR/roster.txt" ]]; then
    echo "Creating roster example..."
    cp "$SCRIPT_DIR/roster.txt.example" "$CONFIG_DIR/roster.txt"
    echo "✓ Created roster template at $CONFIG_DIR/roster.txt"
    echo "  Edit this file to add your team members"
fi

# Create plist with correct username
echo "Creating LaunchAgent plist..."
cat > "$LAUNCH_AGENTS_DIR/$PLIST_NAME" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>KeepAlive</key>
    <dict>
        <key>NetworkState</key>
        <true/>
    </dict>

    <key>Label</key>
    <string>com.simple.mergebot</string>

    <key>StartInterval</key>
    <integer>600</integer>

    <key>ProgramArguments</key>
    <array>
        <string>$BIN_DIR/simple-mergebot.sh</string>
    </array>

    <key>WorkingDirectory</key>
    <string>$BIN_DIR</string>

    <key>RunAtLoad</key>
    <true/>

    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
        <key>LANG</key><string>en_US.UTF-8</string>
        <key>LC_ALL</key><string>en_US.UTF-8</string>

        <key>REPO_URL</key><string>https://github.com/owner/repo</string>
        <key>OWNER</key><string>owner</string>
        <key>REPO</key><string>repo</string>
        <key>TARGET_BASE</key><string>main</string>

        <key>SECOND_PASS_DELAY</key><string>5</string>
        <key>MERGE_RETRY_MAX</key><string>3</string>
        <key>MERGE_RETRY_DELAY</key><string>6</string>

        <key>APP_BRAND_NAME</key><string>SimpleMergeBot</string>
        
        <key>ROSTER_FILE</key><string>$CONFIG_DIR/roster.txt</string>
        <key>SQUAD_DIR</key><string>squadPRs/YourName</string>
        <key>ENABLE_ROSTER_CHECK</key><string>1</string>
        <key>ENABLE_ONE_FILE_CHECK</key><string>1</string>
    </dict>

    <key>StandardOutPath</key>
    <string>$LOG_DIR/simple-mergebot.out.log</string>
    <key>StandardErrorPath</key>
    <string>$LOG_DIR/simple-mergebot.err.log</string>

</dict>
</plist>
EOF

chmod 644 "$LAUNCH_AGENTS_DIR/$PLIST_NAME"

# Validate plist
echo "Validating plist..."
if plutil -lint "$LAUNCH_AGENTS_DIR/$PLIST_NAME" >/dev/null 2>&1; then
    echo "✓ Plist is valid"
else
    echo "✗ Plist validation failed"
    exit 1
fi

# Load LaunchAgent
echo
echo "Loading LaunchAgent..."
DOMAIN="gui/$(id -u)"

# Unload if already loaded
launchctl bootout "$DOMAIN" "$LAUNCH_AGENTS_DIR/$PLIST_NAME" 2>/dev/null || true
launchctl disable "$DOMAIN/com.simple.mergebot" 2>/dev/null || true

# Load
launchctl enable "$DOMAIN/com.simple.mergebot"
launchctl bootstrap "$DOMAIN" "$LAUNCH_AGENTS_DIR/$PLIST_NAME"

echo "✓ LaunchAgent loaded"
echo

# Show status
echo "=== Installation Complete ==="
echo
echo "SimpleMergeBot is now installed and will run every 10 minutes."
echo
echo "Configuration:"
echo "  Script:     $BIN_DIR/simple-mergebot.sh"
echo "  Plist:      $LAUNCH_AGENTS_DIR/$PLIST_NAME"
echo "  Roster:     $CONFIG_DIR/roster.txt"
echo "  Logs:       $LOG_DIR/"
echo
echo "IMPORTANT: Configure before first run:"
echo
echo "1. Edit the plist to set your repository:"
echo "   $LAUNCH_AGENTS_DIR/$PLIST_NAME"
echo
echo "   Update these values:"
echo "   - REPO_URL"
echo "   - OWNER"
echo "   - REPO"
echo "   - TARGET_BASE (if not 'main')"
echo "   - SQUAD_DIR (e.g., squadPRs/Zarin)"
echo
echo "2. Edit the roster file to add your team:"
echo "   $CONFIG_DIR/roster.txt"
echo
echo "   Format: GitHubUsername|Display Name|FileName"
echo "   Example: john-doe|John Doe|JohnDoePR"
echo
echo "3. Optional: Disable validation checks in plist:"
echo "   - Set ENABLE_ROSTER_CHECK to 0 to skip roster validation"
echo "   - Set ENABLE_ONE_FILE_CHECK to 0 to skip one-file policy"
echo
echo "After editing, reload with:"
echo "  launchctl bootout $DOMAIN $LAUNCH_AGENTS_DIR/$PLIST_NAME"
echo "  launchctl bootstrap $DOMAIN $LAUNCH_AGENTS_DIR/$PLIST_NAME"
echo
echo "Useful commands:"
echo "  # View logs"
echo "  tail -f $LOG_DIR/simple-mergebot.out.log"
echo
echo "  # Run manually now"
echo "  launchctl kickstart -k $DOMAIN/com.simple.mergebot"
echo
echo "  # Check status"
echo "  launchctl print $DOMAIN/com.simple.mergebot"
echo
echo "  # Uninstall"
echo "  launchctl bootout $DOMAIN $LAUNCH_AGENTS_DIR/$PLIST_NAME"
echo "  rm $LAUNCH_AGENTS_DIR/$PLIST_NAME"
echo "  rm $BIN_DIR/simple-mergebot.sh"
echo

# Made with Bob
