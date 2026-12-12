#!/usr/bin/env bash
# Builds the iCloud VM's answer ISO and stores it on the Proxmox host.
# Called by terraform_data.windows_unattend_iso
# Env: ADMIN_PASSWORD APOLLO_HOST APOLLO_USER APOLLO_PASSWORD PRODUCT_KEY METRICS_ALLOW_FROM
#      PVE_HOST PVE_USER SSHPASS ISO_STORAGE ISO_NAME
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/iso"

python3 - "$src" "$work/iso" <<'EOF'
import json, os, shutil, sys
from xml.sax.saxutils import escape

src, out = sys.argv[1], sys.argv[2]
xml = open(os.path.join(src, "autounattend.xml"), encoding="utf-8").read()
assert "@ADMIN_PASSWORD@" in xml
open(os.path.join(out, "autounattend.xml"), "w", encoding="utf-8").write(
    xml.replace("@ADMIN_PASSWORD@", escape(os.environ["ADMIN_PASSWORD"])))
shutil.copy(os.path.join(src, "setup.ps1"), out)
json.dump({
    "adminPassword": os.environ["ADMIN_PASSWORD"],
    "apolloHost": os.environ["APOLLO_HOST"],
    "apolloUser": os.environ["APOLLO_USER"],
    "apolloPassword": os.environ["APOLLO_PASSWORD"],
    "productKey": os.environ.get("PRODUCT_KEY", ""),
}, open(os.path.join(out, "secrets.json"), "w"))
json.dump({"metricsAllowFrom": os.environ["METRICS_ALLOW_FROM"]}, open(os.path.join(out, "settings.json"), "w"))
EOF

xorriso -as mkisofs -quiet -J -r -V UNATTEND -o "$work/unattend.iso" "$work/iso"

ssh_opts=(-o BatchMode=no -o StrictHostKeyChecking=yes)
dest=$(sshpass -e ssh "${ssh_opts[@]}" "$PVE_USER@$PVE_HOST" "pvesm path $ISO_STORAGE:iso/$ISO_NAME")
sshpass -e scp "${ssh_opts[@]}" "$work/unattend.iso" "$PVE_USER@$PVE_HOST:$dest"
