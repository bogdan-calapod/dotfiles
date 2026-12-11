#!/bin/bash
# Deploy outlook-sync into its LXC (CT 122 on the .189 Proxmox host).
#
#   ./deploy.sh            copy code + units, reload the timers (2-day every
#                          30 min, 14-day every 3 hours)
#   ./deploy.sh --env      also (re)write /etc/outlook-sync.env, taking the
#                          Nextcloud app password from the macOS Keychain
#                          (service "nextcloud-outlook-sync", account "ryder")
#   ./deploy.sh --run      also start a (2-day) sync right away and show its log
#   ./deploy.sh --trigger-key
#                          also authorize ~/.ssh/outlook_sync_trigger.pub on the
#                          Proxmox host, locked to starting one sync (used by the
#                          sketchybar refresh click via helpers/outlook_refresh.sh)
set -euo pipefail

HOST="${OUTLOOK_SYNC_HOST:-root@192.168.1.189}"
CT="${OUTLOOK_SYNC_CT:-122}"
DIR="$(cd "$(dirname "$0")" && pwd)"

push() { # push <local file> <path in CT> <mode>
	ssh "$HOST" "cat > /tmp/outlook-sync.push && pct push $CT /tmp/outlook-sync.push '$2' --perms $3 && rm /tmp/outlook-sync.push" <"$1"
}

ssh "$HOST" "pct exec $CT -- mkdir -p /opt/outlook-sync"
push "$DIR/outlook_sync.py" /opt/outlook-sync/outlook_sync.py 0755
push "$DIR/outlook-sync.service" /etc/systemd/system/outlook-sync.service 0644
push "$DIR/outlook-sync.timer" /etc/systemd/system/outlook-sync.timer 0644
push "$DIR/outlook-sync-wide.service" /etc/systemd/system/outlook-sync-wide.service 0644
push "$DIR/outlook-sync-wide.timer" /etc/systemd/system/outlook-sync-wide.timer 0644

if [[ " $* " == *" --env "* ]]; then
	pw="$(security find-generic-password -a ryder -s nextcloud-outlook-sync -w)"
	tmp="$(mktemp)"
	trap 'rm -f "$tmp"' EXIT
	sed "s|^NEXTCLOUD_PASSWORD=.*|NEXTCLOUD_PASSWORD=$pw|" "$DIR/outlook-sync.env.example" >"$tmp"
	push "$tmp" /etc/outlook-sync.env 0600
fi

if [[ " $* " == *" --trigger-key "* ]]; then
	pub="$(cat "$HOME/.ssh/outlook_sync_trigger.pub")"
	line="command=\"pct exec $CT -- systemctl start --no-block outlook-sync.service\",restrict $pub"
	# Replace any previous trigger entry, keep everything else untouched. On
	# Proxmox the file is a symlink into /etc/pve, so rewrite the target in
	# place (never mv over the symlink) and keep a backup.
	printf '%s\n' "$line" | ssh "$HOST" "set -e; f=\$(readlink -f /root/.ssh/authorized_keys);
		cp \$f /root/authorized_keys.bak-outlook-sync;
		new=\$(grep -v 'outlook-sync-trigger\$' \$f || true; cat);
		printf '%s\n' \"\$new\" > \$f"
	echo "trigger key authorized on $HOST"
fi

ssh "$HOST" "pct exec $CT -- systemctl daemon-reload"
# Only schedule runs once Claude Code is logged in, so a fresh container
# doesn't start firing failure alerts.
if ssh "$HOST" "pct exec $CT -- test -s /home/outlook/.claude-ai/.credentials.json"; then
	ssh "$HOST" "pct exec $CT -- systemctl enable --now outlook-sync.timer outlook-sync-wide.timer >/dev/null 2>&1"
	echo "deployed to CT $CT on $HOST (timers enabled)"
else
	echo "deployed to CT $CT on $HOST, but Claude Code isn't logged in yet; timer left off."
	echo "  log in: ssh $HOST, pct enter $CT, su - outlook, claude, /login, then re-run ./deploy.sh"
fi

if [[ " $* " == *" --run "* ]]; then
	ssh "$HOST" "pct exec $CT -- systemctl start outlook-sync.service; pct exec $CT -- journalctl -u outlook-sync.service -n 15 --no-pager -o cat"
fi
