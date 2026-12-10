# Security Policy

## Reporting a vulnerability

Please **do not** open a public issue for security problems. Report them
privately to the maintainers through the contact address published on
<https://misblocks.ru> or through the repository's private security advisory
feature.

Include:

- A description of the issue and its impact.
- Steps to reproduce or a proof of concept.
- Affected version/build and platform.
- Any relevant logs with secrets removed.

We will acknowledge the report as soon as possible and coordinate a fix and
disclosure.

## Secrets and credentials

This repository must not contain:

- passwords, API keys, private keys or session tokens;
- `.env` files with real values;
- signing keys, keystores or deployment credentials;
- personal data or private world files.

If a secret is committed by mistake, remove it from the working tree and from
Git history, then rotate it immediately. Deleting it in a later commit is not
enough.

## Local session storage

The native client stores its session token in `user://client.cfg` in plain text
so it can restore the login between launches. Treat that file as sensitive and
do not share it. The editor never asks for or stores the account password; login
happens through the website.
