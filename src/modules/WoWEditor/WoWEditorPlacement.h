#ifndef WOW_EDITOR_PLACEMENT_H
#define WOW_EDITOR_PLACEMENT_H

#include "WoWEditorProtocol.h"

class Player;

namespace WoWEditor::Placement
{
CatalogReply Handle(Player& player, std::string_view operation, std::string_view arguments);
void Cleanup(Player& player);
void Update();
}

#endif
