#!/bin/bash
# Asks for a fixed IP address on the installer's screen. early.sh runs it after its checks, before
# anything is erased. With no key press in 60 seconds, the PC gets its address from the network
# (DHCP), so an install also works with nobody there.
# Writes netplan.yaml, and late.sh puts that on the PC. Without it, the PC uses DHCP.
# TERMINAL, STATE, NET and WAIT are for tests.
set -u
here=$(dirname "$0")
tty=${TERMINAL:-/dev/tty8} run=${STATE:-/run/arcaneos} net=${NET:-/sys/class/net}
export TERM=linux
# shellcheck source=/dev/null # from build.sh
. "$here/settings"

cards=()
for dir in "$net"/e*; do [[ ! -e $dir/device ]] || cards+=("${dir##*/}"); done
((${#cards[@]})) || exit 0
card=${cards[0]}
# Of several cards, take the first one with a cable. A card shows that only while it is on. Then
# turn it off again, because Ubuntu must install without a network.
if ((${#cards[@]} > 1)); then
  for name in "${cards[@]}"; do
    echo 1 >"/proc/sys/net/ipv6/conf/$name/disable_ipv6"
    ip link set "$name" up
  done
  sleep 5
  for name in "${cards[@]}"; do
    [[ $(cat "$net/$name/carrier" 2>/dev/null) != 1 ]] || { card=$name; break; }
  done
  for name in "${cards[@]}"; do
    ip link set "$name" down
    echo 0 >"/proc/sys/net/ipv6/conf/$name/disable_ipv6"
  done
fi 2>/dev/null

# plan ADDRESS: prints the first address of its network, which is often the router.
# plan ADDRESS GATEWAY DNS MAC: prints the settings for Netplan. With bad input, it prints what is wrong.
plan() {
  python3 - "$@" <<'PY'
import ipaddress, sys
def stop(text):
    print(text)
    sys.exit(1)
address, *more = [text.strip() for text in sys.argv[1:]]
try:
    pc = ipaddress.IPv4Interface(address)
except ValueError:
    stop(f"'{address}' is not an IP address such as 192.168.1.50/24.")
if "/" not in address:
    stop(f"Add the size of the network to the address, for example {address}/24.")
network = pc.network
if network.prefixlen > 30 or pc.ip in (network.network_address, network.broadcast_address):
    stop(f"A PC cannot use {address}. The network {network} keeps that address for itself.")
if not more:
    print(next(network.hosts()))
    sys.exit()
gateway, dns, mac = more
try:
    router = ipaddress.IPv4Address(gateway)
except ValueError:
    stop(f"The gateway '{gateway}' is not an IP address.")
if router not in network or router == pc.ip:
    stop(f"The gateway {gateway} must be another address in the network {network}.")
try:
    servers = [str(ipaddress.ip_address(server)) for server in dns.replace(",", " ").split()]
except ValueError:
    stop(f"The DNS server '{dns}' is not an IP address.")
if not servers:
    stop("Without a DNS server, the PC finds no website.")
# systemd-networkd sorts by name and takes the first match, so `fixed` wins over `lan` of late.sh.
print(f"""network:
  version: 2
  ethernets:
    fixed:
      match: {{macaddress: "{mac}"}}
      addresses: ["{pc}"]
      routes: [{{to: default, via: "{gateway}"}}]
      nameservers: {{addresses: {servers}}}
      optional: true""")
PY
}
draw() { sh "$here/screen.sh" network "$@"; }
ask() { read -re -t 600 -p "  $2" -i "$3" "$1"; }

trap 'rm -f "$run/asking"' EXIT
draw "Do you want to give this PC a fixed IP address? Press any key." \
  "Without a key press, it goes on in 60 seconds, and the router picks the address (DHCP)."
exec <"$tty" >"$tty" 2>&1
read -rsn1 -t "${WAIT:-60}" || exit 0
read -rsn 100 -t 0.1 # the rest of a key such as an arrow
address=${ARCANEOS_IP_TEMPLATE:-} gateway='' dns='' error=''
while :; do
  draw "Network card: $card. Change the line and press Enter. An empty IP address means DHCP." ${error:+"$error"}
  before=$address
  ask address "IP address: " "$address" || exit 0
  [[ -n ${address// /} ]] || exit 0
  [[ $address == "$before" ]] || gateway='' dns=''
  router=$(plan "$address") || { error=$router; continue; }
  ask gateway "Gateway:    " "${gateway:-$router}" || exit 0
  ask dns "DNS server: " "${dns:-${ARCANEOS_DNS_TEMPLATE:-$gateway}}" || exit 0
  settings=$(plan "$address" "$gateway" "$dns" "$(cat "$net/$card/address")") || { error=$settings; continue; }
  error=''
  read -rsn1 -t 600 -p $'\n  Press Enter to use this, or any other key to change it.' key || exit 0
  [[ -n $key ]] || break
done
printf '%s\n' "$settings" >"$run/netplan.yaml"
