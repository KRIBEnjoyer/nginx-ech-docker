#!/usr/bin/env python3
"""Read official release metadata for NGINX mainline and stable OpenSSL."""

import json
import os
import re
import urllib.request
from pathlib import Path


USER_AGENT = "release-version-checker"


def fetch_json(url: str) -> list:
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "application/vnd.github+json",
        },
    )
    with urllib.request.urlopen(request, timeout=45) as response:
        return json.loads(response.read().decode("utf-8"))


def latest_nginx_mainline() -> str:
    releases = fetch_json(
        "https://api.github.com/repos/nginx/nginx/releases?per_page=100"
    )

    versions = []
    for release in releases:
        if release.get("draft") or release.get("prerelease"):
            continue

        match = re.fullmatch(
            r"release-(\d+)\.(\d+)\.(\d+)",
            release.get("tag_name", ""),
        )
        if not match:
            continue

        major, minor, patch = (int(part) for part in match.groups())

        # NGINX mainline releases use odd minor version numbers.
        if minor % 2 == 1:
            versions.append(((major, minor, patch), ".".join(match.groups())))

    if not versions:
        raise RuntimeError("Could not find an official NGINX mainline release.")

    return max(versions, key=lambda item: item[0])[1]


def latest_openssl_stable() -> str:
    releases = fetch_json(
        "https://api.github.com/repos/openssl/openssl/releases?per_page=100"
    )

    versions = []
    for release in releases:
        if release.get("draft") or release.get("prerelease"):
            continue

        match = re.fullmatch(
            r"openssl-(\d+)\.(\d+)\.(\d+)",
            release.get("tag_name", ""),
        )
        if not match:
            continue

        version = tuple(int(part) for part in match.groups())

        # ECH server support is available from OpenSSL 4.0 onward.
        if version[0] >= 4:
            versions.append((version, ".".join(match.groups())))

    if not versions:
        raise RuntimeError("Could not find an official stable OpenSSL 4.x-or-newer release.")

    return max(versions, key=lambda item: item[0])[1]


def main() -> None:
    nginx_version = latest_nginx_mainline()
    openssl_version = latest_openssl_stable()

    current = json.loads(Path("versions.json").read_text(encoding="utf-8"))
    force = os.environ.get("FORCE_REBUILD", "").lower() == "true"

    changed = (
        force
        or current.get("nginx") != nginx_version
        or current.get("openssl") != openssl_version
    )

    print(f"Latest NGINX mainline: {nginx_version}")
    print(f"Latest stable OpenSSL with ECH support: {openssl_version}")
    print(f"Force rebuild: {force}")
    print(f"Build required: {changed}")

    output_path = os.environ.get("GITHUB_OUTPUT")
    if output_path:
        with open(output_path, "a", encoding="utf-8") as output:
            output.write(f"nginx={nginx_version}\n")
            output.write(f"openssl={openssl_version}\n")
            output.write(f"changed={'true' if changed else 'false'}\n")


if __name__ == "__main__":
    main()
