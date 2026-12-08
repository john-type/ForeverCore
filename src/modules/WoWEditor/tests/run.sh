#!/usr/bin/env bash
set -euo pipefail

tests_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
module_dir="$(dirname -- "$tests_dir")"
creature_dir="$(cd -- "$module_dir/../../server/game/Entities/Creature" && pwd)"
cxx="${CXX:-c++}"
lua="${LUA:-}"

if [[ -z "$lua" ]]; then
    for candidate in lua5.1 luajit lua lua5.4 lua5.3 lua5.2; do
        if command -v "$candidate" >/dev/null; then
            lua="$candidate"
            break
        fi
    done
fi

if [[ -z "$lua" ]]; then
    echo "Install Lua 5.1 or a compatible interpreter, or set LUA to its executable." >&2
    exit 1
fi

test_build="$(mktemp -d "${TMPDIR:-/tmp}/woweditor-tests.XXXXXXXX")"
trap 'rm -rf -- "$test_build"' EXIT

flags=(-std=c++20 -Wall -Wextra -Wpedantic -I "$module_dir" -I "$creature_dir")
if [[ "${SANITIZE:-0}" == 1 ]]; then
    flags+=(-fsanitize=address,undefined -fno-omit-frame-pointer)
fi

protocol="$module_dir/WoWEditorProtocol.cpp"
"$cxx" "${flags[@]}" "$protocol" "$tests_dir/ProtocolSmoke.cpp" -o "$test_build/protocol-smoke"
"$test_build/protocol-smoke"
echo "Passed: protocol operations, responses, and message bounds"

"$cxx" "${flags[@]}" "$protocol" "$tests_dir/ProtocolStress.cpp" -o "$test_build/protocol-stress"
"$test_build/protocol-stress"
echo "Passed: 60,000 deterministic parser inputs"

"$cxx" "${flags[@]}" "$tests_dir/MeleeOverridesSmoke.cpp" -o "$test_build/melee-overrides-smoke"
"$test_build/melee-overrides-smoke"
echo "Passed: stat range and melee override bounds, level interpolation, and shared Classic and DB2 hit math"

# Compile the actual catalog against stand-ins for model, locale, DB2 and startup logs.
mkdir "$test_build/catalog"
for header in CreatureData DB2Stores Log ObjectMgr Player Util WorldSession; do
    printf '#include "CatalogMocks.h"\n' > "$test_build/catalog/$header.h"
done
"$cxx" -I "$test_build/catalog" "${flags[@]}" -I "$tests_dir" "$protocol" \
    "$module_dir/WoWEditorCatalog.cpp" "$tests_dir/CatalogSmoke.cpp" -o "$test_build/catalog-smoke"
"$test_build/catalog-smoke"
echo "Passed: template and display searches, localization, pagination, and encoded byte budgets"

# Reuse the catalog player, locale and DB2 mocks for native item details and grants.
mkdir "$test_build/item-native"
for header in DB2Stores DB2Structure DatabaseEnv GameTables ItemEnchantmentMgr ItemTemplate Log ObjectMgr Player StringFormat TransmogMgr Util WorldSession; do
    printf '#include "ItemNativeMocks.h"\n' > "$test_build/item-native/$header.h"
done
"$cxx" -I "$test_build/item-native" "${flags[@]}" -I "$tests_dir" \
    "$module_dir/WoWEditorItemNative.cpp" "$tests_dir/ItemNativeSmoke.cpp" -o "$test_build/item-native-smoke"
"$test_build/item-native-smoke"
echo "Passed: native item details, flavor encoding, inventory grants, and replay receipts"

"$cxx" -I "$test_build/item-native" "${flags[@]}" -I "$tests_dir" "$protocol" \
    "$module_dir/WoWEditorArmor.cpp" "$module_dir/WoWEditorItemCatalog.cpp" "$tests_dir/ItemDonorSmoke.cpp" -o "$test_build/item-donor-smoke"
"$test_build/item-donor-smoke"
echo "Passed: native appearance eligibility, donor pagination, candidate validation, and catalog revisions"

"$cxx" -I "$test_build/item-native" "${flags[@]}" -I "$tests_dir" "$protocol" \
    "$module_dir/WoWEditorArmor.cpp" "$module_dir/WoWEditorItemCatalog.cpp" "$tests_dir/ItemIconArmorSmoke.cpp" -o "$test_build/item-icon-armor-smoke"
"$test_build/item-icon-armor-smoke"
echo "Passed: independent Item Maker icons, native appearance preservation, and legacy and new receipt bytes"

# Compile the module's addon hook and name probe against stand-ins for server types.
for header in Chat ChatCommand ChatCommandTags ChatPackets Common Config Creature DB2Stores Define Log Player RBAC ScriptMgr World WorldSession; do
    printf '#include "CoreMocks.h"\n' > "$test_build/$header.h"
done
"$cxx" -I "$test_build" "${flags[@]}" -I "$tests_dir" "$protocol" \
    "$module_dir/WoWEditorScripts.cpp" "$module_dir/WoWEditorNameProbe.cpp" \
    "$tests_dir/AddonHookSmoke.cpp" -o "$test_build/addon-hook-smoke"
"$test_build/addon-hook-smoke"
echo "Passed: mocked server hook and name probe registration, authorization, and updates"

"$cxx" "${flags[@]}" "$protocol" "$tests_dir/ProtocolBridge.cpp" -o "$test_build/protocol-bridge"
"$lua" "$tests_dir/AddonSmoke.lua" "$module_dir/addon/WoWEditor/WoWEditor.lua" "$test_build/protocol-bridge"
"$lua" "$tests_dir/Phase2AddonSmoke.lua" "$module_dir/addon/WoWEditor"
"$lua" "$tests_dir/ItemMakerAddonSmoke.lua" "$module_dir/addon/WoWEditor" "$tests_dir"
