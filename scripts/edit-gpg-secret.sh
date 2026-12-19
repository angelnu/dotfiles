#!/bin/bash
# Exports the secret keys from the CURRENT keyring, age-encrypts them to the
# single age recipient registered for <username>, and writes them to
# .chezmoisecrets/gnupg/<username>/secret-keys.asc.age - the blob the
# run_onchange_after_33-gpg-import script reads on that user's machines.
#
# This captures whatever secret keys are in the local keyring, so run it on
# your own machine, as yourself. As with edit-ssh-secret.sh, an *existing*
# blob can only be replaced by someone who can decrypt it - i.e. the owning
# user - so each person is kept to their own key. First-time setup (no blob
# yet) is unguarded; the age recipient for <username> must already be in
# .chezmoidata/identities.yaml.
set -euo pipefail

GPG_USER="${1:-}"
[ -n "$GPG_USER" ] || { echo "usage: $0 <username>" >&2; exit 1; }

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SECRET_DIR="$REPO_DIR/.chezmoisecrets/gnupg/$GPG_USER"
SECRET_FILE="$SECRET_DIR/secret-keys.asc.age"
IDENTITIES_FILE="$REPO_DIR/.chezmoidata/identities.yaml"
IDENTITY="$HOME/.config/sops/age/keys.txt"

for cmd in age yq gpg; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: $cmd not found on PATH" >&2; exit 1; }
done
[ -f "$IDENTITY" ] || { echo "ERROR: age identity not found at $IDENTITY" >&2; exit 1; }

# Bracket notation with the username embedded as a literal string, not yq's
# env()/--arg mechanisms - not portable across the two unrelated tools both
# called "yq" (same workaround as edit-ssh-secret.sh).
ESCAPED_USER=$(printf '%s' "$GPG_USER" | sed 's/\\/\\\\/g; s/"/\\"/g')
RECIPIENT="$(yq -r ".identities[\"${ESCAPED_USER}\"].age_recipient // \"\"" "$IDENTITIES_FILE")"
[ -n "$RECIPIENT" ] || { echo "ERROR: no identities.age_recipient entry for \"$GPG_USER\" in $IDENTITIES_FILE" >&2; exit 1; }

# Overwriting an existing blob requires being able to decrypt it first - the
# guard that keeps each person to their own key.
if [ -f "$SECRET_FILE" ]; then
    age -d -i "$IDENTITY" "$SECRET_FILE" >/dev/null || {
        echo "ERROR: cannot decrypt existing $SECRET_FILE - are you \"$GPG_USER\"?" >&2
        exit 1
    }
fi

TMPFILE="$(mktemp "${TMPDIR:-/tmp}/gpg-secret.XXXXXX")"
trap 'rm -f "$TMPFILE"' EXIT

# Armored export of every secret key in this keyring (matching public parts
# come along automatically). No passphrase needed to export.
gpg --batch --yes --armor --export-secret-keys > "$TMPFILE"
[ -s "$TMPFILE" ] || { echo "ERROR: no secret keys in this keyring to export" >&2; exit 1; }

mkdir -p "$SECRET_DIR"
age -r "$RECIPIENT" -o "$SECRET_FILE" "$TMPFILE"

echo "==> Exported $(gpg --batch --list-secret-keys --with-colons 2>/dev/null | grep -c '^sec:') secret key(s)"
echo "==> Encrypted to $GPG_USER's recipient: $SECRET_FILE"
echo "==> Review with: git -C \"$REPO_DIR\" diff --stat, then commit and push when ready"
echo "==> On $GPG_USER's machines it imports automatically on: chezmoi update"
