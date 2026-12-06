#ifndef WOW_EDITOR_CATALOG_H
#define WOW_EDITOR_CATALOG_H

#include "WoWEditorProtocol.h"
#include <cstdint>

class Player;

namespace WoWEditor::Catalog
{
bool IsVisibleDisplayID(std::uint32_t display);
void Initialize();
CatalogReply Handle(Player& player, std::string_view operation, std::string_view args);
}

#endif
