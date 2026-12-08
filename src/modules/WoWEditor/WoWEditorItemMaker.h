#ifndef WOWEDITOR_ITEM_MAKER_H
#define WOWEDITOR_ITEM_MAKER_H

#include "WoWEditorProtocol.h"
#include <functional>

class Player;

namespace WoWEditor::ItemMaker
{
struct ArmorDraft;
using PublishCompletion = std::function<void(CatalogReply)>;

bool Available();
void Update();
CatalogReply Handle(Player& player, std::string_view operation, std::string_view arguments);
CatalogReply Submit(std::uint32_t account, std::string_view key, ArmorDraft draft, PublishCompletion completion);
bool Publishing(std::uint32_t account, std::string_view key);
void UpdateDrafts();
}

void AddSC_wow_editor_item_maker();

#endif
