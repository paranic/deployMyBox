###################################
# Various linux bash sniplets     #
# that would become handy someday #
###################################

#
# List apt repositories that complain about a missing or expired key
# (apt-key was removed in Debian 13: each repository now references its own
#  keyring with Signed-By in /etc/apt/sources.list.d/*.sources, so fix the
#  broken one by downloading that vendor's key again, then run apt update)
#
sudo apt update 2>&1 | grep -E "^(W|E):" | grep -E "NO_PUBKEY|KEYEXPIRED|EXPKEYSIG|is not signed"

#
# Show which keyring each third-party repository is signed with
#
grep -H "Signed-By" /etc/apt/sources.list.d/*.sources

#
# Import a repository key into a scoped keyring (modern replacement for apt-key adv)
#   import_key <name> <key-url>
#
import_key() {
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "$2" | gpg --dearmor | sudo tee "/etc/apt/keyrings/$1.gpg" >/dev/null
  sudo chmod 0644 "/etc/apt/keyrings/$1.gpg"
}
