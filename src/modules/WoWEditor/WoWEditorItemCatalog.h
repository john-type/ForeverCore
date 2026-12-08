#ifndef WOW_EDITOR_ITEM_CATALOG_H
#define WOW_EDITOR_ITEM_CATALOG_H

#include "WoWEditorProtocol.h"

class Player;

namespace WoWEditor::ItemCatalog
{
// Call from the world thread after the native item templates and appearances are loaded.
void Initialize();
bool Ready();
bool ContainsCustom(std::uint32_t itemId);
bool ContainsIcon(std::uint32_t fileDataId);
// The item must already be committed, verified and available through native lookups.
void Published(std::uint32_t itemId);
CatalogReply Read(Player const& player, std::string_view arguments);
CatalogReply ReadDonors(Player const& player, std::string_view arguments);
CatalogReply ReadAppearances(Player const& player, std::string_view arguments);
CatalogReply ReadIcons(Player const& player, std::string_view arguments);
}

#endif
