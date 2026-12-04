#!/usr/bin/env bash
# ci.sh - pipeline CI lokal Sentra: lint -> test -> build -> smoke
# Pemakaian: ./ci.sh              (semua stage)
#            ./ci.sh lint test    (stage tertentu saja)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

IMAGE="${IMAGE:-sentra}"
TAG="${TAG:-$(git rev-parse --short HEAD 2>/dev/null || echo dev)}"
PORT_UJI="${PORT_UJI:-18080}"
NAMA_UJI="sentra-ci-$$"
HASIL=()

bersihkan() { docker rm -f "$NAMA_UJI" >/dev/null 2>&1 || true; }
trap bersihkan EXIT

cetak_ringkasan() {
    printf '\n===== RINGKASAN PIPELINE (%s:%s) =====\n' "$IMAGE" "$TAG"
    printf '%s\n' "${HASIL[@]}"
}

# PENTING: tiap perintah di dalam stage diakhiri '|| return 1'.
# Function ini dipanggil dari dalam 'if', sehingga set -e tidak berlaku.
tahap_lint() {
    local daftar=(./*.sh)
    if [[ -d lib ]]; then daftar+=(lib/*.sh); fi
    if [[ -d hooks ]]; then daftar+=(hooks/*); fi
    shellcheck -x "${daftar[@]}" || return 1
    python3 -m py_compile src/app.py || return 1
}

tahap_test() {
    [[ -d .venv ]] || python3 -m venv .venv || return 1
    .venv/bin/pip install -q -r requirements.txt \
        -r requirements-dev.txt || return 1
    .venv/bin/python -m pytest -q --junitxml=laporan-test.xml tests || return 1
}

tahap_build() {
    docker build -q -t "$IMAGE:$TAG" . >/dev/null || return 1
    echo "image siap: $IMAGE:$TAG"
}

tahap_smoke() {
    docker run -d --name "$NAMA_UJI" -p "$PORT_UJI:5000" \
        "$IMAGE:$TAG" >/dev/null || return 1
    for _ in $(seq 1 15); do
        if curl -fsS "http://127.0.0.1:$PORT_UJI/health" >/dev/null 2>&1
        then echo "health check OK"; return 0; fi
        sleep 1
    done
    docker logs "$NAMA_UJI" 2>&1 | tail -n 20 >&2
    return 1
}

jalankan() {
    local nama="$1" fn="$2" mulai durasi
    printf '\n==> [%s]\n' "$nama"
    mulai=$(date +%s)
    if "$fn"; then
        durasi=$(( $(date +%s) - mulai ))
        HASIL+=("$(printf '%-6s LULUS %3ss' "$nama" "$durasi")")
    else
        durasi=$(( $(date +%s) - mulai ))
        HASIL+=("$(printf '%-6s GAGAL %3ss' "$nama" "$durasi")")
        cetak_ringkasan
        echo "Pipeline BERHENTI di stage '$nama'." >&2
        exit 1
    fi
}

[[ $# -gt 0 ]] || set -- lint test build smoke

for s in "$@"; do
    case "$s" in
        lint)  jalankan lint tahap_lint ;;
        test)  jalankan test tahap_test ;;
        build) jalankan build tahap_build ;;
        smoke) jalankan smoke tahap_smoke ;;
        *) echo "Stage tidak dikenal: $s" >&2; exit 64 ;;
    esac
done

cetak_ringkasan
echo "Pipeline LULUS."
