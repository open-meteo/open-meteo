#!/usr/bin/env bash
set -euo pipefail

main() {
    if [[ $EUID -ne 0 ]]; then
        echo "Run this script as root (using sudo)." >&2
        exit 1
    fi

    # shellcheck source=/dev/null
    . /etc/os-release
    case "${ID:-}:${VERSION_CODENAME:-}" in
        ubuntu:jammy|ubuntu:noble) ;;
        *) echo "This installer supports Ubuntu 22.04 and 24.04 only." >&2; exit 1 ;;
    esac
    if [[ $(dpkg --print-architecture) != amd64 ]]; then
        echo "The Open-Meteo APT repository supports amd64 only." >&2
        exit 1
    fi

    work_dir=$(mktemp -d)
    trap 'rm -rf -- "$work_dir"' EXIT

    # https://apt.open-meteo.com/public.key
    # Fingerprint 32477E49623DAA4EF9B322A2E6D9BD390F8226AE
    cat > "$work_dir/openmeteo.asc" <<'PUBLIC_KEY'
-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEZrItgxYJKwYBBAHaRw8BAQdA7ddKjvfsIZ9dEsgOV+DYBevGzgbCsE7Ve6ZN
m+9vhae0IE9wZW4tTWV0ZW8gPGluZm9Ab3Blbi1tZXRlby5jb20+iJMEExYKADsC
GwMFCwkIBwICIgIGFQoJCAsCBBYCAwECHgcCF4AWIQQyR35JYj2qTvmzIqLm2b05
D4ImrgUCZrItvwAKCRDm2b05D4ImrlFPAQDiMSGCWO5vYUukbFEyAijzW6WdeHem
4SOUDq9WWhXLtQD8D1VHGlWoy/OC7sd4/llRM8yeaOeZI4E4nvgLMVBqoQ64OARm
si2DEgorBgEEAZdVAQUBAQdAo5/XJLETB6qsHr3nZJgs/2HURjy7X0yJb7nHt5MQ
gzMDAQgHiHgEGBYKACACGwwWIQQyR35JYj2qTvmzIqLm2b05D4ImrgUCZrIt/wAK
CRDm2b05D4ImrkM7AQC6ya2C1Llkj2Qcv6vJe2IFPixg/ZrO7g0qcUIOTlV/3QEA
jgmbM8kTUjSOn0SW7eSz1qrGdzCgRttKJrfWjxOI8wQ=
=fOgt
-----END PGP PUBLIC KEY BLOCK-----
PUBLIC_KEY

    cat > "$work_dir/openmeteo-api.sources" <<EOF
Types: deb
URIs: https://apt.open-meteo.com
Suites: $VERSION_CODENAME
Components: main
Architectures: amd64
Signed-By: /etc/apt/keyrings/openmeteo.asc
EOF

    # Avoid conflicting Signed-By entries when migrating from the old instructions.
    legacy=/etc/apt/sources.list.d/openmeteo-api.list
    legacy_entry="deb [arch=amd64 signed-by=/usr/share/keyrings/openmeteo-archive-keyring.gpg] https://apt.open-meteo.com $VERSION_CODENAME main"
    if [[ -e $legacy ]] && ! cmp -s "$legacy" <(echo "$legacy_entry"); then
        echo "Review the custom APT source in $legacy before running this installer." >&2
        exit 1
    fi

    install -d -m 0755 /etc/apt/keyrings
    install -m 0644 "$work_dir/openmeteo.asc" /etc/apt/keyrings/openmeteo.asc
    install -m 0644 "$work_dir/openmeteo-api.sources" /etc/apt/sources.list.d/openmeteo-api.sources
    rm -f -- "$legacy"
    echo "Repository configured. Run sudo apt update && sudo apt install openmeteo-api"
}

main "$@"
