# Debian 13 test box for tests/linux/debian-test.sh: the packages lab-asus is
# expected to have, user ak. Debian names bat and fd "batcat" and "fdfind".
#   docker build -t dotfiles-debian13-test tests/linux
FROM debian:13
RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      zsh git perl python3 rsync jq curl ca-certificates vim-tiny tmux bat fd-find less procps \
 && rm -rf /var/lib/apt/lists/* \
 && useradd -m -s /usr/bin/zsh ak
USER ak
WORKDIR /home/ak
