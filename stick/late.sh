#!/bin/sh
# Runs in the installer after the install, with the new system at /target.
# Copies the arcaneos files in, and writes the network config with this machine's real interface names.
set -eux
umask 022 # cp must keep the modes that build.sh set
src=/cdrom/arcaneos
sh "$src/screen.sh" step 3 || true
t=/target

. "$src/settings"
user=$ARCANEOS_USER
cp -R "$src/root/." "$t/"
install -D -m 644 "$src/settings" "$t/etc/arcaneos/settings"
# Agents are root on their own box.
install -d -m 750 "$t/etc/sudoers.d"
echo "$user ALL=(ALL) NOPASSWD:ALL" >"$t/etc/sudoers.d/90-arcaneos"
chmod 440 "$t/etc/sudoers.d/90-arcaneos"
chmod 755 "$t/usr/local/sbin/arcaneos-firstboot" "$t/usr/local/sbin/net-watchdog" \
  "$t/usr/local/sbin/arcaneos-kernel-check" "$t/usr/local/sbin/arcaneos-desktop-setup" "$t/usr/local/bin/arcaneos-space" \
  "$t/etc/update-motd.d/01-arcaneos" "$t/usr/local/lib/arcaneos/release" \
  "$t/usr/local/lib/arcaneos/console" "$t/usr/local/lib/arcaneos/panel" "$t/usr/local/bin/google-chrome" \
  "$t/usr/local/lib/systemd/system-generators/arcaneos-cores"
install -D -m 644 "$src/build-id" "$t/etc/arcaneos/build-id"
# What the box was installed from. Each update adds a line.
install -D -m 644 "$src/history.jsonl" "$t/var/lib/arcaneos/history.jsonl"

install -d -m 700 "$t/home/$user/.ssh"
install -m 600 "$src/authorized_keys" "$t/home/$user/.ssh/authorized_keys"
curtin in-target -- chown -R "$user:$user" "/home/$user/.ssh"
# The skills of ARCANEOS_SKILLS. Codex reads this folder, and Claude Code follows the links.
if [ -d "$src/skills" ]; then
  mkdir -p "$t/home/$user/.agents" "$t/home/$user/.claude/skills"
  cp -R "$src/skills" "$t/home/$user/.agents/skills"
  for skill in "$src"/skills/*/; do
    skill=$(basename "$skill")
    ln -s "../../.agents/skills/$skill" "$t/home/$user/.claude/skills/$skill"
  done
  curtin in-target -- chown -R "$user:$user" "/home/$user/.agents" "/home/$user/.claude"
fi

# The build's SSH host key, the only one sshd offers (00-arcaneos.conf), so the
# setup machine knows the box before it boots.
rm -f "$t"/etc/ssh/ssh_host_*
install -m 600 "$src/ssh_host_ed25519_key" "$t/etc/ssh/ssh_host_ed25519_key"
install -m 644 "$src/ssh_host_ed25519_key.pub" "$t/etc/ssh/ssh_host_ed25519_key.pub"

# With the package layer, the newer kernel is there already. Without it, the kernel comes from
# build.sh. The box boots the newer kernel by default because it is the newest.
if [ -d "$src/debs" ]; then
  mkdir -p "$t/var/cache/arcaneos"
  cp "$src"/debs/*.deb "$t/var/cache/arcaneos/"
  curtin in-target -- sh -c 'dpkg -i /var/cache/arcaneos/*.deb'
  # The kernel's own GRUB hook does not run in the installer, so the first boot
  # would still use the old kernel.
  curtin in-target -- update-grub
fi

# Remove `console=tty9` from the installed system: Ubuntu copies boot flags over,
# and a failed boot on the installed PC must show its messages on the main screen.
sed -i 's/ *console=tty9//g' "$t/etc/default/grub" "$t"/etc/default/grub.d/*.cfg "$t/boot/grub/grub.cfg" || true

# Only Ethernet, with DHCP.
# dhcp-identifier: Ubuntu's initramfs asks for an address with the MAC address as its ID. With
# another ID here, the router sees two computers, and the PC gets a new address at a restart.
# Hyper-V synthetic NICs (hv_netvsc) keep eth* names instead of en*.
rm -f "$t"/etc/netplan/*.yaml
printf 'network:\n  version: 2\n  ethernets:\n    lan:\n      match: {name: "en*"}\n      dhcp4: true\n      dhcp-identifier: mac\n      optional: true\n    lan-eth:\n      match: {name: "eth*"}\n      dhcp4: true\n      dhcp-identifier: mac\n      optional: true\n' \
  >"$t/etc/netplan/60-arcaneos.yaml"
chmod 600 "$t/etc/netplan/60-arcaneos.yaml"
# The fixed address, if somebody gave one (network.sh).
[ ! -s /run/arcaneos/netplan.yaml ] || install -m 600 /run/arcaneos/netplan.yaml "$t/etc/netplan/61-arcaneos-fixed.yaml"

curtin in-target -- systemctl enable arcaneos-firstboot.service hw-watchdog-load.service \
  net-watchdog.timer chrony-wait.service cpu-performance.service arcaneos-kernel-check.service arcaneos-firewall.service \
  arcaneos-vm-power-key.service
curtin in-target -- systemctl mask sleep.target suspend.target hibernate.target \
  hybrid-sleep.target suspend-then-hibernate.target
# /tmp on disk. The 26.04 default is a RAM tmpfs that agents fill.
curtin in-target -- systemctl mask tmp.mount
curtin in-target -- /usr/local/lib/arcaneos/console "first boot pending"
sh "$src/screen.sh" step 4 || true
