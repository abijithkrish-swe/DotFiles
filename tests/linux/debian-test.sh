#!/bin/sh
# Deploys this repo into a fresh Debian 13 home (user ak, 4 GB)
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
repo_tar "$1" | docker run --rm -i --hostname dotbox --memory 4g -e MODE=$mode \
  -v "$R/tests/linux/debian-in-container.sh:/t.sh:ro" \
  dotfiles-debian13-test sh -c 'cat > /tmp/repo.tar && sh /t.sh'
[ "$mode" = check ] || exit 0

# Another distro: deploy refuses until setup ran (and writes nothing), then works.
echo "--- the same box claiming to be Ubuntu:"
repo_tar | docker run --rm -i --user root --hostname other-box dotfiles-debian13-test sh -c '
  cat > /tmp/repo.tar; cp --remove-destination /usr/lib/os-release /etc/os-release
  sed -i "s/^ID=debian/ID=ubuntu/; s/^PRETTY_NAME=.*/PRETTY_NAME=\"Ubuntu (test)\"/" /etc/os-release
  su ak -c "mkdir -p ~/r && tar -xf /tmp/repo.tar -C ~/r && cd ~/r
    if sh ./install_copy.sh deploy --force > /tmp/a.log 2>&1; then echo \"XX  deploy without setup\"; exit 1; fi
    grep -q \"install_copy.sh setup\" /tmp/a.log && [ ! -e ~/.zsh.d ] && echo \"ok  deploy asks for setup first, nothing written\" || { echo \"XX  refusal\"; cat /tmp/a.log; exit 1; }
    sh ./install_copy.sh setup --defaults > /tmp/b.log 2>&1 && grep -q \"rough edges\" /tmp/b.log && sh ./install_copy.sh deploy --force > /tmp/c.log 2>&1 && [ -d ~/.zsh.d ] \
      && echo \"ok  setup warns, then deploy works\" || { echo \"XX  setup or deploy\"; tail -5 /tmp/b.log /tmp/c.log; exit 1; }"'
