#!/usr/bin/env bash
# Downloads the CC0 factory assets used by the map build.
# All of them are Poly Haven assets under CC0: no attribution required, commercial use allowed.
set -euo pipefail
OUT="${1:-mapassets}"
mkdir -p "$OUT"

MODELS="modular_factory_facade modular_industrial_pipes_01 modular_airduct_circular_01 caged_hanging_light barrel_03 cardboard_box_01 metal_tool_chest drill_press_01 concrete_road_barrier industrial_storage_cart"
TEX="concrete_floor_02 concrete_panels"

for id in $MODELS; do
  d="$OUT/$id"; mkdir -p "$d"
  json=$(curl -fsSL "https://api.polyhaven.com/files/$id")
  fbx=$(printf '%s' "$json" | jq -r '.fbx["1k"].fbx.url // empty')
  if [ -z "$fbx" ]; then echo "MISSING fbx: $id"; continue; fi
  curl -fsSL -o "$d/$(basename "$fbx")" "$fbx"
  printf '%s' "$json" \
    | jq -r '.fbx["1k"].fbx.include.textures // {} | to_entries[] | select(.key|test("diff|nor_gl|emissive")) | .value.url' \
    | while read -r u; do [ -n "$u" ] && curl -fsSL -o "$d/$(basename "$u")" "$u"; done
  echo "$id: $(du -sh "$d" | cut -f1)"
done

mkdir -p "$OUT/_textures"
for t in $TEX; do
  json=$(curl -fsSL "https://api.polyhaven.com/files/$t")
  u=$(printf '%s' "$json" | jq -r '.Diffuse["1k"].jpg.url // .Diffuse["1k"].png.url // empty')
  if [ -n "$u" ]; then curl -fsSL -o "$OUT/_textures/${t}.jpg" "$u"; echo "texture $t: $(stat -c%s "$OUT/_textures/${t}.jpg") bytes"; fi
done

echo "=== map assets ==="
du -sh "$OUT"
find "$OUT" -type f | wc -l
