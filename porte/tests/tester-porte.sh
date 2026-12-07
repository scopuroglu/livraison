#!/usr/bin/env bash
# Banc de la porte : installer.sh et porte-livraison, modes git et image, dans un conteneur Debian 13 jetable.
#   bash porte/tests/tester-porte.sh        (Docker requis ; installe sudo et git depuis les miroirs Debian)
set -euo pipefail
RACINE="$(cd "$(dirname "$0")/../.." && pwd -P)"
docker run --rm -v "$RACINE":/livraison:ro debian:trixie-slim bash /livraison/porte/tests/dans-debian.sh
