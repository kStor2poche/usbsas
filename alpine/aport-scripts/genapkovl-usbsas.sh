#!/bin/sh -e
# vim:noet:

HOSTNAME="$1"
if [ -z "$HOSTNAME" ]; then
	echo "usage: $0 hostname"
	exit 1
fi

cleanup() {
	rm -rf "$tmp"
}

makefile() {
	OWNER="$1"
	PERMS="$2"
	FILENAME="$3"
	cat > "$FILENAME"
	chown "$OWNER" "$FILENAME"
	chmod "$PERMS" "$FILENAME"
}

rc_add() {
	mkdir -p "$tmp"/etc/runlevels/"$2"
	ln -sf /etc/init.d/"$1" "$tmp"/etc/runlevels/"$2"/"$1"
}

rc_del() {
	rm -f "$tmp"/etc/runlevels/"$2"/"$1"
}

tmp="$(mktemp -d)"
trap cleanup EXIT

mkdir -p "$tmp"/etc
makefile root:root 0644 "$tmp"/etc/hostname <<EOF
$HOSTNAME
EOF

mkdir -p "$tmp"/etc/network
makefile root:root 0644 "$tmp"/etc/network/interfaces <<EOF
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
EOF

mkdir -p "$tmp"/etc/apk
makefile root:root 0644 "$tmp"/etc/apk/world <<EOF
alpine-base
usbsas
openssh
doas
shadow
EOF

: "${ADMIN_PASSWORD_HASH:?Set ADMIN_PASSWORD_HASH in the build environment (use openssl passwd -6 to generate it)}"
case "$ADMIN_PASSWORD_HASH" in
	\$6\$*) ;;
	*)
		echo "Use a sha512 password hash (hint: use openssl passwd -6)" >&2
		exit 1
		;;
esac
: "${ADMIN_SSH_PUBKEY:?Set ADMIN_SSH_PUBKEY in the build environment}"
case "$ADMIN_SSH_PUBKEY" in
	ssh-ed25519\ *) ;;
	*)
		echo "Use a single-line ssh-ed25519 public key" >&2
		exit 1
		;;
esac

makefile root:root 0400 "$tmp"/etc/doas.conf <<EOF
permit :wheel as root
permit nopass admin as root cmd /sbin/lbu args status
EOF

mkdir -p "$tmp"/etc/ssh/authorized_keys
chown root:root "$tmp"/etc/ssh/authorized_keys
chmod 0755 "$tmp"/etc/ssh/authorized_keys
printf '%s\n' "$ADMIN_SSH_PUBKEY" > "$tmp"/etc/ssh/authorized_keys/admin
chown root:root "$tmp"/etc/ssh/authorized_keys/admin
chmod 0644 "$tmp"/etc/ssh/authorized_keys/admin

mkdir -p "$tmp"/etc/ssh
makefile root:root 0600 "$tmp"/etc/ssh/sshd_config << EOF
Port 22
PermitRootLogin no
AllowUsers admin

PubkeyAuthentication yes
AuthorizedKeysFile /etc/ssh/authorized_keys/%u
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthenticationMethods publickey
PermitEmptyPasswords no

HostKey /etc/ssh/ssh_host_ed25519_key
MaxAuthTries 3
LoginGraceTime 30

X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding no
PermitTunnel no
PermitUserEnvironment no
ClientAliveInterval 300
ClientAliveCountMax 2

Subsystem sftp internal-sftp
EOF

makefile root:root 0600 "$tmp"/etc/admin-password.hash <<EOF
$password_hash
EOF

mkdir -p "$tmp"/etc/local.d
makefile root:root 0755 "$tmp"/etc/local.d/00-admin-provision.start <<EOF
#!/bin/sh
set -eu

if ! id admin >/dev/null 2>&1; then
	grep -q '^wheel:' /etc/group || addgroup -S wheel
	adduser -D -h /home/admin -s /bin/ash -G wheel admin
	usermod -p "$(cat /etc/admin-password.hash)" admin
fi

# Keep root unavailable for password login; doas uses admin's password.
root_hash=$(awk -F: '$1 == "root" { print $2 }' /etc/shadow)
case "$root_hash" in
	'!'*|'*'*) ;;
	*) passwd -l root ;;
esac

# Generate a unique host key on this device, not in the shared image.
ssh-keygen -A
sshd -t

rm -f /etc/admin-password.hash
EOF

mkdir -p "$tmp"/etc/profile.d
makefile root:root 0644 "$tmp"/etc/profile.d/00-lbu-reminder.sh <<'EOF'
# Remind admin about uncommitted Alpine local-backup changes at interactive login.
case "$-" in
	*i*) ;;
	*) return ;;
esac

[ "$(id -un 2>/dev/null)" = admin ] || return

if pending=$(doas /sbin/lbu status 2>/dev/null); then
	if [ -n "$pending" ]; then
		printf '\nReminder: Alpine has changes not saved with lbu commit.\n'
		printf '%s\n' "$pending"
		printf 'save them with\n\tdoas lbu commit\n\n'
	fi
else
	printf '\nWarning: unable to check whether you have unsaved configuration changes.\n'
	printf 'check with\n\tdoas lbu status\nand save potential changes with\n\tdoas lbu commit\n\n'
fi
EOF

# first, remove mdev
rc_del mdev sysinit
rc_del hwdrivers sysinit

rc_add devfs sysinit
rc_add dmesg sysinit
rc_add hwdrivers sysinit
rc_add modloop sysinit
rc_add udev sysinit
rc_add udev-trigger sysinit
rc_add udev-settle sysinit
rc_add udev-postmount sysinit

rc_add hwclock boot
rc_add modules boot
rc_add sysctl boot
rc_add hostname boot
rc_add bootmisc boot
rc_add syslog boot
rc_add networking boot
rc_add local boot

rc_add hid-dealer default
rc_add usbsas-server default
rc_add freshclam default
rc_add usbsas-analyzer-server default
rc_add usbsas-kiosk default
rc_add sshd default

rc_add mount-ro shutdown
rc_add killprocs shutdown
rc_add savecache shutdown

tar -c -C "$tmp" etc | gzip -9n > $HOSTNAME.apkovl.tar.gz
