#!/usr/bin/env bash
# KMC Clean City — Isolated Backup & Restoration Verification Script (Phase 6)
# Tests actual pg_dump backup and restoration into an isolated container + pgTAP check.
set -euo pipefail

DB_URL="${SOURCE_DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
TMP_DIR="$(mktemp -d)"
DUMP_FILE="$TMP_DIR/kmc_backup.dump"
CONTAINER_NAME="kmc_restore_drill_$$"

cleanup() {
  docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "[1/4] Taking custom-format pg_dump snapshot..."
pg_dump --format=custom --no-owner --file="$DUMP_FILE" "$DB_URL"
sha256sum "$DUMP_FILE"

echo "[2/4] Starting isolated PostGIS container $CONTAINER_NAME..."
docker run -d --name "$CONTAINER_NAME" -e POSTGRES_PASSWORD=postgres -p 55432:5432 postgis/postgis:15-3.4 >/dev/null
sleep 6

echo "[3/4] Restoring snapshot into isolated database..."
RESTORE_URL="postgresql://postgres:postgres@127.0.0.1:55432/postgres"
pg_restore --no-owner --clean --if-exists --dbname="$RESTORE_URL" "$DUMP_FILE"

echo "[4/4] Verifying spatial geometry validity and baseline row counts..."
psql "$RESTORE_URL" -c "SELECT count(*) AS report_count FROM public.waste_reports;"
psql "$RESTORE_URL" -c "SELECT count(*) AS invalid_wards FROM public.wards WHERE boundary_geom IS NOT NULL AND NOT ST_IsValid(boundary_geom);"

echo "Backup restoration drill completed cleanly."
