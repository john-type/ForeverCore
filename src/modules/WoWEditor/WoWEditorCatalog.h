#ifndef WOW_EDITOR_CATALOG_H
#define WOW_EDITOR_CATALOG_H

#include "WoWEditorProtocol.h"

class Player;

namespace WoWEditor::Catalog
{
void Initialize();
CatalogReply Handle(Player& player, std::string_view operation, std::string_view args);
}

#endif
