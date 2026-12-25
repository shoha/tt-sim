#!/usr/bin/env bash
set -euo pipefail

# Repeatable one-way sync of the runtime character creator asset trees from
# godot-character-creator into tt-sim.
#
# NEVER touches addons/character_creator/ (tt-sim owns its performance-baked
# runtime, shaders, and prop attacher there). Preserves tt-sim-owned assets & Wave 12A+ metadata:
#   - assets/base_mesh/base_body.glb (socketless 2D-atlas head)
#   - assets/base_mesh/mpfb2_board_pack.mpfb2cache
#   - assets/animations/ (tt-sim Mixamo 18-clip RPG animation library)
#   - assets/materials/face_atlas_2d*.png, face_marks_atlas.png, hair_*.png
#   - tt-sim-authored assets/garments & assets/props folders (additive sync, no --delete)
#   - tt-sim-authored manifest metadata keys (material_roles, hair_mode, tall_crown, flowing,
#     proxy_silhouette, proxy_silhouette_tris, assistive_aid, replaces_bones, slot, aesthetic_tags)
# Excludes Blender working files (*.blend, *.blend1) and Godot 4.8 sidecars
# (*.import, *.uid) so Godot 4.7.2 generates fresh ones during --import.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SOURCE_ROOT="${1:-${CHARACTER_CREATOR_SRC:-/Users/hannah.shore/dev/godot-character-creator}}"

if [[ ! -d "${SOURCE_ROOT}/assets/base_mesh" ]]; then
	echo "error: character creator source not found at ${SOURCE_ROOT}" >&2
	exit 1
fi

sync_tree() {
	local rel="$1"
	shift
	local src="${SOURCE_ROOT}/${rel}/"
	local dst="${TARGET_ROOT}/${rel}/"
	if [[ ! -d "${src}" ]]; then
		echo "error: missing source directory ${src}" >&2
		exit 1
	fi
	mkdir -p "${dst}"
	rsync -a --delete \
		--exclude='*.blend' \
		--exclude='*.blend1' \
		--exclude='*.import' \
		--exclude='*.uid' \
		--exclude='.DS_Store' \
		--exclude='.source_rev' \
		"$@" \
		"${src}" "${dst}"
}

sync_catalog_tree() {
	local rel="$1"
	local src="${SOURCE_ROOT}/${rel}/"
	local dst="${TARGET_ROOT}/${rel}/"
	if [[ ! -d "${src}" ]]; then
		return 0
	fi
	mkdir -p "${dst}"
	# Additive sync (no --delete) so tt-sim-authored Wave 12A+ assets are preserved,
	# and exclude *.json so tt-sim manifest metadata is merged below instead of overwritten.
	rsync -a \
		--exclude='*.blend' \
		--exclude='*.blend1' \
		--exclude='*.import' \
		--exclude='*.uid' \
		--exclude='*.json' \
		--exclude='.DS_Store' \
		--exclude='.source_rev' \
		"${src}" "${dst}"
	python3 - "${src}" "${dst}" <<'PY'
import glob, json, os, sys

src_root, dst_root = sys.argv[1], sys.argv[2]
PRESERVE_KEYS = (
    "material_roles",
    "hair_mode",
    "tall_crown",
    "flowing",
    "proxy_silhouette",
    "proxy_silhouette_tris",
    "assistive_aid",
    "replaces_bones",
    "slot",
)
for src_json in sorted(glob.glob(os.path.join(src_root, "*", "*.json"))):
    rel_path = os.path.relpath(src_json, src_root)
    dst_json = os.path.join(dst_root, rel_path)
    os.makedirs(os.path.dirname(dst_json), exist_ok=True)
    with open(src_json, "r", encoding="utf-8") as f:
        src_data = json.load(f)
    if not os.path.exists(dst_json):
        merged = src_data
    else:
        with open(dst_json, "r", encoding="utf-8") as f:
            dst_data = json.load(f)
        merged = dict(src_data)
        for key in PRESERVE_KEYS:
            if key in dst_data:
                merged[key] = dst_data[key]
        src_tags = list(src_data.get("aesthetic_tags", []))
        dst_tags = list(dst_data.get("aesthetic_tags", []))
        if dst_tags:
            seen = set(src_tags)
            for t in dst_tags:
                if t not in seen:
                    src_tags.append(t)
                    seen.add(t)
            merged["aesthetic_tags"] = src_tags
    with open(dst_json, "w", encoding="utf-8") as f:
        json.dump(merged, f, indent=2)
        f.write("\n")
PY
}

sync_tree "assets/base_mesh" --exclude='base_body.glb' --exclude='*.mpfb2cache'
sync_catalog_tree "assets/garments"
sync_catalog_tree "assets/props"
sync_tree "assets/materials" \
	--exclude='face_atlas_2d*.png' \
	--exclude='face_marks_atlas.png' \
	--exclude='hair_card_albedo.png' \
	--exclude='hair_card_ao_id.png' \
	--exclude='hair_strands_albedo.png' \
	--exclude='hair_strands_normal.png'

SOURCE_REV="$(git -C "${SOURCE_ROOT}" rev-parse HEAD 2>/dev/null || echo "unknown")"
SOURCE_SHORT="$(git -C "${SOURCE_ROOT}" rev-parse --short HEAD 2>/dev/null || echo "unknown")"
{
	echo "source=${SOURCE_ROOT}"
	echo "rev=${SOURCE_REV}"
} > "${TARGET_ROOT}/addons/character_creator/.source_rev"

echo "Synced character creator runtime assets from ${SOURCE_ROOT} (${SOURCE_SHORT})."
echo "Next: run /Applications/Godot.app/Contents/MacOS/Godot --headless --import --path ${TARGET_ROOT}"
