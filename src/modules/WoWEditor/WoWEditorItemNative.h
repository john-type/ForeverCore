#ifndef WOWEDITOR_ITEM_NATIVE_H
#define WOWEDITOR_ITEM_NATIVE_H

#include "WoWEditorProtocol.h"
#include <cstdint>

class Player;

namespace WoWEditor::ItemMaker
{
std::uint32_t NaturalArmorDurability(std::uint8_t subclass, std::uint8_t slot, std::uint8_t quality, std::uint16_t level);
CatalogReply ReadItemDetail(Player const& player, std::string_view arguments, bool text);
CatalogReply GrantItem(Player& player, std::string_view arguments);
}

#endif
