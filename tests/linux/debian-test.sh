#!/bin/sh
# Deploys this repo into a fresh Debian 13 home (user ak, host lab-asus, 4 GB)
# in a throwaway container and checks the result. Needs Docker; the user
# approves each docker command. Nothing outside the container is written.
# The repo goes in as a tar on stdin (Colima shares only ~ with containers).
#   docker build -t dotfiles-debian13-test tests/linux     # once
#   sh tests/linux/debian-test.sh            # working tree (incl. uncommitted)
#   sh tests/linux/debian-test.sh main       # a ref, e.g. main (MODE=baseline)
set -e
R=$(cd "$(dirname "$0")/../.." && pwd)
if [ -n "$1" ]; then mode=baseline; else mode=check; fi
repo_tar() {
  if [ -n "$1" ]; then git -C "$R" archive --format=tar "$1"
  else  # tracked + new files of the working tree, without Backup/ and .git
    # (no macOS xattrs: Debian's tar warns about each one)
    (cd "$R" && git ls-files -co --exclude-standard | grep -v '^Backup/' \
      | COPYFILE_DISABLE=1 tar --no-xattrs -cf - -T -)
  fi
}
# the in-container script always comes from the working tree, so main can be
# measured with the same checks
repo_tar "$1" | docker run --rm -i --hostname lab-asus --memory 4g -e MODE=$mode \
  -v "$R/tests/linux/debian-in-container.sh:/t.sh:ro" \
  dotfiles-debian13-test sh -c 'cat > /tmp/repo.tar && sh /t.sh'
[ "$mode" = check ] || exit 0

# The guard: the same box claiming to be Ubuntu must refuse to deploy (and
# write nothing), and go on with DOTFILES_ALLOW_LINUX=1.
echo "--- guard on a distro other than Debian 13:"
repo_tar | docker run --rm -i --user root --hostname other-box dotfiles-debian13-test sh -c '
  cat > /tmp/repo.tar; cp --remove-destination /usr/lib/os-release /etc/os-release
  sed -i "s/^ID=debian/ID=ubuntu/; s/^PRETTY_NAME=.*/PRETTY_NAME=\"Ubuntu (test)\"/" /etc/os-release
  su ak -c "mkdir -p ~/r && tar -xf /tmp/repo.tar -C ~/r && cd ~/r
    if sh ./install_copy.sh deploy --force > /tmp/a.log 2>&1; then echo \"XX  refused on Ubuntu\"; exit 1; fi
    grep -q \"Debian 13 only\" /tmp/a.log && [ ! -e ~/.zsh.d ] && echo \"ok  refused on Ubuntu, nothing written\" || { echo \"XX  refusal\"; cat /tmp/a.log; exit 1; }
    DOTFILES_ALLOW_LINUX=1 sh ./install_copy.sh deploy --force > /tmp/b.log 2>&1 && grep -q untested /tmp/b.log && [ -d ~/.zsh.d ] \
      && echo \"ok  DOTFILES_ALLOW_LINUX=1 deploys with a warning\" || { echo \"XX  override\"; tail -5 /tmp/b.log; exit 1; }
    grep -q \"no host profile\" /tmp/b.log && echo \"ok  other host: no profile\" || { echo \"XX  profile line\"; exit 1; }"'
