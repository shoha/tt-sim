#!/usr/bin/env bash
# Compiles tt-sim's engine-agnostic pure C++17 core files into a standalone static library
# (libttcore.a) with ZERO godot-cpp include paths, then links and runs test_core.
#
# Usage:
#   bash native/core/build_and_test.sh [--out-dir <dir>]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NATIVE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_DIR="$NATIVE_DIR/src"
TP_DIR="$NATIVE_DIR/thirdparty"
CXX="${CXX:-clang++}"
AR="${AR:-ar}"
CXXFLAGS=(-std=c++17 -O2 -ffp-contract=off -Wall -Wextra -Wno-unused-parameter -I"$SRC_DIR" -I"$SCRIPT_DIR" -I"$TP_DIR")

OUT_DIR=""
while [[ $# -gt 0 ]]; do
	case "$1" in
		--out-dir)
			if [[ $# -lt 2 ]]; then
				echo "Usage: $0 [--out-dir <dir>]" >&2
				exit 2
			fi
			OUT_DIR="$2"
			shift 2
			;;
		*)
			echo "Usage: $0 [--out-dir <dir>]" >&2
			exit 2
			;;
	esac
done

CORE_HEADERS=(
	"$SRC_DIR/manner_fit_core.h"
	"$SRC_DIR/manner_mesh_core.h"
	"$SRC_DIR/map_codec_core.h"
	"$SRC_DIR/terra_core.h"
	"$SRC_DIR/terra_hole_core.h"
	"$SRC_DIR/terra_kinds.h"
	"$SRC_DIR/terra_math.h"
	"$SRC_DIR/terra_pool.h"
	"$SRC_DIR/terra_sha256.h"
	"$SRC_DIR/terra_stage_table.h"
	"$SRC_DIR/terra_stages.h"
	"$SRC_DIR/terra_tile_hash.h"
	"$SRC_DIR/terrain_fields.h"
	"$SRC_DIR/visibility_core.h"
	"$SRC_DIR/water_bodies_core.h"
	"$SRC_DIR/water_flow_core.h"
	"$SRC_DIR/water_hydrology_core.h"
	"$SRC_DIR/tree_tables_core.h"
	"$SCRIPT_DIR/fire_core.h"
	"$SCRIPT_DIR/terra_open_core.h"
	"$SCRIPT_DIR/occlusion_core.h"
)

CORE_SRCS=(
	"$SRC_DIR/kinds/terra_kind_cliff.cpp"
	"$SRC_DIR/kinds/terra_kind_erode.cpp"
	"$SRC_DIR/kinds/terra_kind_hill.cpp"
	"$SRC_DIR/kinds/terra_kind_hole.cpp"
	"$SRC_DIR/kinds/terra_kind_level.cpp"
	"$SRC_DIR/kinds/terra_kind_paint.cpp"
	"$SRC_DIR/kinds/terra_kind_path.cpp"
	"$SRC_DIR/kinds/terra_kind_plane.cpp"
	"$SRC_DIR/kinds/terra_kind_ramp.cpp"
	"$SRC_DIR/kinds/terra_kind_ridge.cpp"
	"$SRC_DIR/kinds/terra_kind_sculpt.cpp"
	"$SRC_DIR/kinds/terra_kind_stroke.cpp"
	"$SRC_DIR/kinds/terra_kind_terrace.cpp"
	"$SRC_DIR/kinds/terra_kind_wall.cpp"
	"$SRC_DIR/terra_compose.cpp"
	"$SRC_DIR/terra_fields.cpp"
	"$SRC_DIR/terra_kinds.cpp"
	"$SRC_DIR/terra_paths.cpp"
	"$SRC_DIR/terra_river_profile.cpp"
	"$SRC_DIR/terra_stage_table.cpp"
	"$SRC_DIR/terra_water.cpp"
	"$SRC_DIR/terrain_fields.cpp"
	"$SRC_DIR/manner_fit_core.cpp"
	"$SRC_DIR/manner_mesh_core.cpp"
	"$SRC_DIR/map_codec_core.cpp"
	"$SRC_DIR/visibility_core.cpp"
	"$SRC_DIR/water_bodies_core.cpp"
	"$SRC_DIR/water_flow_core.cpp"
	"$SRC_DIR/water_hydrology_core.cpp"
	"$SRC_DIR/tree_tables_core.cpp"
	"$SCRIPT_DIR/fire_core.cpp"
	"$SCRIPT_DIR/terra_open_core.cpp"
	"$SCRIPT_DIR/occlusion_core.cpp"
)

# Guardrail: fail immediately if any pure core source or header includes godot_cpp/gdextension.
if grep -rnE '^[[:space:]]*#[[:space:]]*include[[:space:]]*[<"](godot_cpp|gdextension_interface)' "${CORE_HEADERS[@]}" "${CORE_SRCS[@]}"; then
	echo "ERROR: pure C++17 core files must have zero godot_cpp includes" >&2
	exit 1
fi

BUILD_DIR="$(mktemp -d /tmp/ttcore_build_XXXXXX)"
trap 'rm -rf "$BUILD_DIR"' EXIT

echo "Building libttcore.a (${#CORE_SRCS[@]} pure C++17 translation units, 0 godot-cpp includes)..."
OBJS=()
for src in "${CORE_SRCS[@]}"; do
	base="$(basename "$src" .cpp)"
	obj="$BUILD_DIR/$base.o"
	"$CXX" "${CXXFLAGS[@]}" -c "$src" -o "$obj"
	OBJS+=("$obj")
done

"$AR" rcs "$BUILD_DIR/libttcore.a" "${OBJS[@]}"
LIB_SIZE="$(stat -f%z "$BUILD_DIR/libttcore.a" 2>/dev/null || stat -c%s "$BUILD_DIR/libttcore.a")"
echo "Built $BUILD_DIR/libttcore.a ($LIB_SIZE bytes)"

if [[ -n "$OUT_DIR" ]]; then
	mkdir -p "$OUT_DIR"
	cp "$BUILD_DIR/libttcore.a" "$OUT_DIR/libttcore.a"
	echo "Copied static archive to $OUT_DIR/libttcore.a"
fi

# Link all static kind registrars cleanly (-Wl,-force_load on macOS, --whole-archive on GNU ld).
if [[ "$(uname -s)" == "Darwin" ]]; then
	LINK_LIB=(-Wl,-force_load,"$BUILD_DIR/libttcore.a")
else
	LINK_LIB=(-Wl,--whole-archive "$BUILD_DIR/libttcore.a" -Wl,--no-whole-archive)
fi

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_core"
"$BUILD_DIR/test_core"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_water_bodies_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_water_bodies_core"
"$BUILD_DIR/test_water_bodies_core"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_water_flow_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_water_flow_core"
"$BUILD_DIR/test_water_flow_core"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_water_hydrology_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_water_hydrology_core"
"$BUILD_DIR/test_water_hydrology_core"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_tree_tables_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_tree_tables_core"
"$BUILD_DIR/test_tree_tables_core"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_manner_mesh_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_manner_mesh_core"
"$BUILD_DIR/test_manner_mesh_core"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/test_map_codec_core.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/test_map_codec_core"
"$BUILD_DIR/test_map_codec_core"

# Verify zero arm64 FMA instructions in fire_core.o, terra_open_core.o, occlusion_core.o, and map_codec_core.o on arm64.
if [[ "$(uname -m)" == "arm64" || "$(uname -m)" == "aarch64" ]] && command -v objdump >/dev/null 2>&1; then
	for obj_name in fire_core.o terra_open_core.o occlusion_core.o map_codec_core.o; do
		FMA_COUNT="$(objdump -d "$BUILD_DIR/$obj_name" | grep -cE '\b(fmadd|fmsub|fnmadd|fnmsub|fmla|fmls)\b' || true)"
		if [[ "$FMA_COUNT" != "0" ]]; then
			echo "ERROR: $obj_name emitted $FMA_COUNT arm64 FMA instructions (-ffp-contract=off required)" >&2
			exit 1
		fi
		echo "Verified $obj_name: 0 arm64 FMA instructions"
	done
fi

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/tests/fire_core_test.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/fire_core_test"
"$BUILD_DIR/fire_core_test"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/tests/terra_open_core_test.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/terra_open_core_test"
"$BUILD_DIR/terra_open_core_test"

"$CXX" "${CXXFLAGS[@]}" "$SCRIPT_DIR/tests/occlusion_core_test.cpp" "${LINK_LIB[@]}" -lpthread -o "$BUILD_DIR/occlusion_core_test"
"$BUILD_DIR/occlusion_core_test"

# Run fire_core_test, terra_open_core_test, and occlusion_core_test under ASan + UBSan (+ libc++ extensive hardening when supported).
SAN_FLAGS=(-std=c++17 -O1 -g -ffp-contract=off -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -Wall -Wextra -Wno-unused-parameter -I"$SRC_DIR" -I"$SCRIPT_DIR" -I"$TP_DIR")
if "$CXX" -std=c++17 -D_LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_EXTENSIVE -x c++ -fsyntax-only /dev/null 2>/dev/null; then
	SAN_FLAGS+=(-D_LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_EXTENSIVE)
fi
"$CXX" "${SAN_FLAGS[@]}" "$SCRIPT_DIR/fire_core.cpp" "$SCRIPT_DIR/tests/fire_core_test.cpp" -lpthread -o "$BUILD_DIR/fire_core_test_san"
"$BUILD_DIR/fire_core_test_san"

# FastNoiseLite.h intentionally wraps signed 32-bit ints in its PrimeX/PrimeY lattice hash;
# exempt only thirdparty/FastNoiseLite.h from signed-integer-overflow so terra_open_core.cpp
# runs full ASan + UBSan (including signed-integer-overflow) + libc++ extensive hardening.
OPEN_SAN_FLAGS=("${SAN_FLAGS[@]}")
FNL_IGNORELIST="$BUILD_DIR/fnl_ubsan_ignore.txt"
printf '[signed-integer-overflow]\nsrc:*FastNoiseLite.h\n' > "$FNL_IGNORELIST"
if "$CXX" -std=c++17 -fsanitize=undefined -fsanitize-ignorelist="$FNL_IGNORELIST" -x c++ -fsyntax-only /dev/null 2>/dev/null; then
	OPEN_SAN_FLAGS+=("-fsanitize-ignorelist=$FNL_IGNORELIST")
else
	OPEN_SAN_FLAGS+=(-fno-sanitize=signed-integer-overflow)
fi
"$CXX" "${OPEN_SAN_FLAGS[@]}" "$SCRIPT_DIR/terra_open_core.cpp" "$SCRIPT_DIR/tests/terra_open_core_test.cpp" -lpthread -o "$BUILD_DIR/terra_open_core_test_san"
"$BUILD_DIR/terra_open_core_test_san"

"$CXX" "${SAN_FLAGS[@]}" "$SCRIPT_DIR/occlusion_core.cpp" "$SCRIPT_DIR/tests/occlusion_core_test.cpp" -lpthread -o "$BUILD_DIR/occlusion_core_test_san"
"$BUILD_DIR/occlusion_core_test_san"

"$CXX" "${SAN_FLAGS[@]}" "$SRC_DIR/map_codec_core.cpp" "$SCRIPT_DIR/test_map_codec_core.cpp" -lpthread -o "$BUILD_DIR/map_codec_core_test_san"
"$BUILD_DIR/map_codec_core_test_san"
