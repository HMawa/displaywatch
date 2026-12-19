# Security Policy

## Supported versions

Only the latest revision on the `main` branch receives security fixes. Historical revisions and forks are not maintained separately.

## Reporting a vulnerability

Please **do not** disclose an unfixed vulnerability in a public issue, discussion, or pull request, and do not attach directly exploitable details.

Use GitHub private vulnerability reporting: repository page → **Security** → **Advisories** → **Report a vulnerability**, or open:

<https://github.com/HMawa/displaywatch/security/advisories/new>

Please include as much of the following as you can:

- affected commit or version, Windows version, and PowerShell version;
- reproduction steps or a minimal sample;
- actual impact (for example: log injection or spoofing, an unexpected file write/delete, information disclosure, or a privilege boundary bypass).

## Scope

In scope: the PowerShell scripts and inline C# code in this repository, its wrapper `.cmd` scripts, and default configuration.
Out of scope: vulnerabilities in Windows, GPU drivers, `nvidia-smi`, or other third-party software; modified copies of this project.

## What to expect

This is a personally maintained project. There is no fixed response or fix timeline; reports will be acknowledged and fixed on a best-effort basis, with credit in the release notes if you wish. Please keep the report private until a fix is released.

## Safe research

Research on your own devices or in an environment you are explicitly authorized to test is welcome. Do not access, modify, or disclose other people's data, and do not test against public production environments or devices you do not own.
