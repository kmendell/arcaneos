#!/usr/bin/env bash
# Sets up GitHub on an arcaneOS box from the setup machine: a gh login of its own, which
# the user approves in a browser, a GitHub SSH key that stays on the box, a git identity,
# and pushes over SSH. With SIGN=1, commits and tags are signed with that key,
# registered on GitHub as a signing key, so they show Verified.
# Needs gh on this machine, to register that key. Without it, run `ssh -t <host> gh auth login`.
#   GIT_NAME=... GIT_EMAIL=... [SIGN=1] stick/github.sh <ssh-host>
# GIT_NAME and GIT_EMAIL default to this machine's git config.
# Safe to run again. Each step skips what already works.
set -euo pipefail
host=${1:?usage: github.sh <ssh-host>}
# Check the PC's own key. A shared connection could already be forwarding this computer's agent.
r() { ssh -a -S none -o BatchMode=yes -o ConnectTimeout=10 "$host" "$@"; }
gh auth token --hostname github.com >/dev/null 2>&1 || {
  echo "github: gh is not signed in on this computer. Sign in on the PC itself:
  ssh -t $host gh auth login --hostname github.com --git-protocol ssh --web" >&2
  exit 1
}
name=$(r hostname)
# P-384, because OpenSSH advises against 256-bit curves such as Ed25519 until post-quantum keys are
# practical. Those need OpenSSH 10.6, which Ubuntu 26.04 does not have, and GitHub refuses them. The
# connections are post-quantum already.
key=$(r 'echo ~/.ssh/id_ecdsa.pub')

# gh: its own login. A copy of this machine's token would have more rights than the box
# needs, and it stops working when gh here renews it. In a file, so fresh SSH and agent
# sessions can use it. This prints a code and a URL, and waits for the user.
if ! r 'gh auth status --hostname github.com >/dev/null 2>&1'; then
  echo "github: $name gets its own GitHub login. Approve it in your browser:"
  r 'umask 077; gh auth login --hostname github.com --git-protocol ssh --skip-ssh-key --insecure-storage --web &&
    chmod 700 ~/.config/gh && chmod 600 ~/.config/gh/hosts.yml ~/.config/gh/config.yml' </dev/null
fi

# GitHub's host keys from its API, then a key for Git over SSH. The private
# key stays on the box; this machine registers the public key.
gh api meta --jq '.ssh_keys[] | "github.com " + .' |
  r 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/known_hosts &&
     while read -r line; do grep -qxF "$line" ~/.ssh/known_hosts || echo "$line" >>~/.ssh/known_hosts; done'
# The test -e, because without that file ssh tries the other keys.
if ! r "test -e ${key%.pub} && ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes -i ${key%.pub} -T git@github.com </dev/null 2>&1 | grep -q 'successfully authenticated'"; then
  r "test -e ${key%.pub} || ssh-keygen -q -t ecdsa -b 384 -N '' -C \"\$(whoami)@\$(hostname) GitHub\" -f ${key%.pub}"
  pub=$(mktemp)
  r "cat $key" >"$pub"
  gh ssh-key add "$pub" --title "$name GitHub $(date +%F)"
  rm -f "$pub"
fi

git_name=${GIT_NAME:-$(git config --global user.name || true)}
git_email=${GIT_EMAIL:-$(git config --global user.email || true)}
[[ -n $git_name && -n $git_email ]] || { echo "github: set GIT_NAME and GIT_EMAIL" >&2; exit 1; }
r "git config --global user.name $(printf %q "$git_name") && git config --global user.email $(printf %q "$git_email") &&
   git config --global url.git@github.com:.pushInsteadOf https://github.com/ && git config --global init.defaultBranch main"
if [[ ${SIGN:-} == 1 ]]; then
  r "git config --global gpg.format ssh && git config --global user.signingkey $key &&
     git config --global commit.gpgsign true && git config --global tag.gpgsign true &&
     echo \"\$(git config --global user.email) \$(cat $key)\" >>~/.ssh/allowed_signers && sort -uo ~/.ssh/allowed_signers ~/.ssh/allowed_signers &&
     git config --global gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers"
  pub=$(mktemp)
  r "cat $key" >"$pub"
  # Needs the admin:ssh_signing_key scope: gh auth refresh -s admin:ssh_signing_key
  signing_keys=$(gh api user/ssh_signing_keys --jq '.[].key')
  grep -qF "$(awk '{ print $2 }' "$pub")" <<<"$signing_keys" ||
    gh ssh-key add "$pub" --type signing --title "$name signing $(date +%F)"
  rm -f "$pub"
fi

# For stacked pull requests. It needs the login, so first boot cannot install it.
r 'gh extension list | grep -q github/gh-stack || gh extension install github/gh-stack' ||
  echo "github: could not install gh stack. Later, on the PC: gh extension install github/gh-stack" >&2

echo "== $name: GitHub checks"
# GitHub exits 1 even when it accepts the key.
r 'login=$(gh api user --jq .login) || exit
   echo "gh: $login"
   reply=$(ssh -T git@github.com </dev/null 2>&1) || :
   echo "$reply" | grep -ow "successfully authenticated" || {
     echo "github: SSH check failed: $reply" >&2
     exit 1
   }
   echo "signing: $(git config --global gpg.format) key, commits $(git config --global commit.gpgsign)"'
