# Agent rules: lab-asus (Debian 13, 4 GB RAM)

1. There is no toolshelf on this device. Run `node`, `npm`, `python3` and
   build tools directly. Install project dependencies in the project folder.
   For Python, use a project venv.
2. Tools are in `~/Components/<Tool>/<version>/`. The approved versions are in
   `~/.config/components/components.conf`. If you must add a tool or version,
   use the official Linux x64 build. Make sure that its checksum is correct.
   Then add its line to that file. The user approves these commands.
3. Do not use sudo, apt or `curl | sh`. If a system package is missing, tell
   the user the command to run.
4. The user is often away, and a command that asks stops your work. Do all
   other work first. Do not try a different command to avoid the question.
5. Push only to feature branches. Do not force-push. Do not delete remote
   branches. Merge to `main` or `master` only after the user approves.
6. Do not read, copy or show secrets: `~/.ssh`, `~/.gnupg`,
   `~/.config/secrets`, tokens, `.env` files. If git asks for a login, stop
   and tell the user. Do not put a token in a remote URL.
7. This device has 4 GB of RAM. Run one build at a time. Stop the servers that
   you started.
