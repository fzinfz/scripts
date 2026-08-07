# env
/data/scripts/my/app-ports.sh
- check system env for python/nodejs/docker/etc

# global

code files: UTF-8 no BOM

always create: .gitigore , and auto add default ignored path

local dev HOST: always 0.0.0.0 instead of localhost
- nodejs: support `npm run dev` , write `--host 0.0.0.0` in package.json

# linux
if sshpass failed : /data/scripts/python/ssh_run.py

# docs
if user ask to create docs
- if project: README.md
- if script.ext : script.md
- if hardware, intro pin cabling in .md

# python
prefer `uv run`

# nodejs
always separate .html/.css/.js files unless user ask create single .html file


