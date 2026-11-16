#!/bin/sh
# Rebuilds the IFC parts libraries that ship in the app from the dimension tables in Catalogs/data:
#   Catalogs/data/*.json  ->  Catalogs/source/*.json  ->  App/CivilStudioDesktop/Resources/Catalogs/*.ifc
set -e
cd "$(dirname "$0")/.."
python3 Catalogs/build_sources.py
BUILD="${CIVILSTUDIO_SPM_BUILD:-Packages/CivilCore/.build}"
(cd Packages/CivilCore && swift build --build-path "$OLDPWD/$BUILD" --product civilstudio >/dev/null 2>&1 || swift build --build-path "$BUILD" --product civilstudio)
CLI="$(find "$BUILD" Packages/CivilCore/"$BUILD" -name civilstudio -type f -perm +111 2>/dev/null | head -1)"
"$CLI" build-catalog Catalogs/source/*.json -o App/CivilStudioDesktop/Resources/Catalogs
