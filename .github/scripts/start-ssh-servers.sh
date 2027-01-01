#!/bin/bash
# start-ssh-servers.sh <folder>: starts two SSH servers of the system for SSHServerTests, without root.
# Port 50222 is a normal server. Port 50223 is a jump server, which only forwards connections.
# Both only accept a new key, and only from this computer.
set -euo pipefail

folder=$1
mkdir -p "$folder"
chmod 700 "$folder"
for name in host_key user_key; do
  ssh-keygen -q -t ecdsa -m PEM -N "" -f "$folder/$name"
done
cp "$folder/user_key.pub" "$folder/authorized_keys"
chmod 600 "$folder/authorized_keys"
id -un > "$folder/username"

start() {
  local port=$1
  {
    printf '%s\n' "Port $port" "ListenAddress 127.0.0.1" "HostKey \"$folder/host_key\"" \
      "AuthorizedKeysFile \"$folder/authorized_keys\"" "PidFile \"$folder/$port.pid\"" \
      "PasswordAuthentication no" "KbdInteractiveAuthentication no" "UsePAM no" "StrictModes no" \
      "${@:2}"
  } > "$folder/$port.conf"
  # sshd starts itself again for each connection, and needs an absolute path for that
  "$(PATH=$PATH:/usr/sbin command -v sshd)" -f "$folder/$port.conf" -E "$folder/$port.log"
}
start 50222 "Subsystem sftp internal-sftp"
start 50223 "PermitTTY no" "ForceCommand false" "AllowTcpForwarding local"

# Makes sure that they work before a test depends on them
ssh=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes -i "$folder/user_key")
ssh "${ssh[@]}" -p 50222 127.0.0.1 true
echo pwd | sftp "${ssh[@]}" -P 50222 -b - 127.0.0.1
if ssh "${ssh[@]}" -p 50223 127.0.0.1 true; then
  echo "The jump server must not run commands"
  exit 1
fi
ssh "${ssh[@]}" -o ProxyCommand="ssh ${ssh[*]} -p 50223 -W 127.0.0.1:50222 127.0.0.1" -p 50222 127.0.0.1 true
echo "Both SSH servers are running"
