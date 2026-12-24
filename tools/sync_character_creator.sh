#!/usr/bin/env bash
set -euo pipefail

# Repeatable one-way sync of the runtime character creator asset trees from
# godot-character-creator into tt-sim.
#
# NEVER touches addons/character_creator/ (tt-sim owns its performance-baked
# runtime, shaders, and prop attacher there). Preserves tt-sim-owned assets:
#   - assets/base_mesh/base_body.glb (socketless 2D-atlas head)
#   - assets/base_mesh/mpfb2_board_pack.mpfb2cache
#   - assets/animations/ (tt-sim Mixamo 18-clip RPG animation library)
#   - assets/materials/face_atlas_2d*.png & face_marks_atlas.png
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

sync_tree "assets/base_mesh" --exclude='base_body.glb' --exclude='*.mpfb2cache'
sync_tree "assets/garments"
if [[ -d "${SOURCE_ROOT}/assets/props" ]]; then
	sync_tree "assets/props"
fi
sync_tree "assets/materials" \
	--exclude='face_atlas_2d.png' \
	--exclude='face_atlas_2d_mask.png' \
	--exclude='face_marks_atlas.png'

SOURCE_REV="$(git -C "${SOURCE_ROOT}" rev-parse HEAD 2>/dev/null || echo "unknown")"
SOURCE_SHORT="$(git -C "${SOURCE_ROOT}" rev-parse --short HEAD 2>/dev/null || echo "unknown")"
{
	echo "source=${SOURCE_ROOT}"
	echo "rev=${SOURCE_REV}"
} > "${TARGET_ROOT}/addons/character_creator/.source_rev"

echo "Synced character creator runtime assets from ${SOURCE_ROOT} (${SOURCE_SHORT})."
echo "Next: run /Applications/Godot.app/Contents/MacOS/Godot --headless --import --path ${TARGET_ROOT}"
