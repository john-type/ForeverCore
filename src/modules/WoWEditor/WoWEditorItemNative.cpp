#include "WoWEditorItemNative.h"
#include "WoWEditorItemCatalog.h"
#include "DB2Stores.h"
#include "GameTables.h"
#include "ItemEnchantmentMgr.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "StringFormat.h"
#include "TransmogMgr.h"
#include "Util.h"
#include "WorldSession.h"
#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cmath>
#include <deque>
#include <limits>
#include <unordered_map>

namespace WoWEditor::ItemMaker
{
namespace
{
constexpr std::size_t MaxFlavorBytes = 96;
static_assert(MaxFlavorBytes * 2 <= PayloadBudget);

template <typename Number>
std::optional<Number> ParseNumber(std::string_view text, int base = 10)
{
    if (text.empty())
        return std::nullopt;

    Number value;
    auto const [end, error] = std::from_chars(text.data(), text.data() + text.size(), value, base);
    if (error != std::errc{} || end != text.data() + text.size())
        return std::nullopt;
    return value;
}

CatalogReply FlavorText(ItemTemplate const& item, Player const& player)
{
    LocaleConstant const locale = player.GetSession() ? player.GetSession()->GetSessionDbLocaleIndex() : LOCALE_enUS;
    char const* flavor = item.ExtendedData->Description[locale];
    if (!flavor || !*flavor)
        flavor = item.ExtendedData->Description[LOCALE_enUS];
    if (!flavor || !*flavor)
        return { true, "-" };

    std::string_view raw = flavor;
    std::size_t length = std::min(raw.size(), MaxFlavorBytes);
    if (length < raw.size())
        while (length && (static_cast<unsigned char>(raw[length]) & 0xC0) == 0x80)
            --length;
    raw = raw.substr(0, length);

    std::wstring validated;
    if (raw.empty() || !Utf8toWStr(raw, validated))
        return { true, "-" };
    return { true, Trinity::Impl::ByteArrayToHexStr(reinterpret_cast<uint8 const*>(raw.data()), raw.size()) };
}

enum AttributeBit : unsigned
{
    Strength = 1u << 0,
    Agility = 1u << 1,
    Stamina = 1u << 2,
    Intellect = 1u << 3,
    Spirit = 1u << 4
};

unsigned AttributeMask(int32 stat)
{
    switch (stat)
    {
        case ITEM_MOD_STRENGTH: return Strength;
        case ITEM_MOD_AGILITY: return Agility;
        case ITEM_MOD_STAMINA: return Stamina;
        case ITEM_MOD_INTELLECT: return Intellect;
        case ITEM_MOD_SPIRIT: return Spirit;
        case ITEM_MOD_AGI_STR_INT: return Agility | Strength | Intellect;
        case ITEM_MOD_AGI_STR: return Agility | Strength;
        case ITEM_MOD_AGI_INT: return Agility | Intellect;
        case ITEM_MOD_STR_INT: return Strength | Intellect;
        default: return 0;
    }
}

struct ItemStats
{
    std::array<int64, 5> Attributes{};
    int64 ExtraArmor = 0;
};

std::optional<ItemStats> ReadNativeStats(ItemTemplate const& item)
{
    if (item.GetPlayerLevelToItemLevelCurveId() || item.GetItemLevelOffsetCurveId())
        return std::nullopt;

    uint32 const level = item.GetBaseItemLevel();
    float const points = GetRandomPropertyPoints(level, item.GetQuality(), item.GetInventoryType(), item.GetSubClass());
    GtItemSocketCostPerLevelEntry const* socketCost = sItemSocketCostPerLevelGameTable.GetRow(level);
    GtStaminaMultByILvl const* stamina = sStaminaMultByILvlGameTable.GetRow(level);
    float const staminaMultiplier = stamina ? GetIlvlStatMultiplier(stamina, item.GetInventoryType()) : 1.0f;
    ItemStats stats;
    for (uint32 index = 0; index < MAX_ITEM_PROTO_STATS; ++index)
    {
        int32 const type = item.GetStatModifierBonusStat(index);
        unsigned const attributes = AttributeMask(type);
        if (!attributes && type != ITEM_MOD_EXTRA_ARMOR)
            continue;

        float amount = 0.0f;
        if (points)
        {
            amount = float(item.GetStatPercentEditor(index) * points) * 0.0001f;
            if (socketCost)
                amount -= float(item.GetStatPercentageOfSocket(index) * socketCost->SocketCost);
        }
        if (type == ITEM_MOD_STAMINA)
            amount *= staminaMultiplier;

        double const rounded = std::round(amount);
        if (!std::isfinite(rounded) || rounded < std::numeric_limits<int32>::min() || rounded > std::numeric_limits<int32>::max())
            return std::nullopt;

        int32 const value = int32(rounded);
        if (type == ITEM_MOD_EXTRA_ARMOR)
            stats.ExtraArmor += value;
        for (std::size_t number = 0; number < stats.Attributes.size(); ++number)
            if (attributes & (1u << number))
                stats.Attributes[number] += value;
    }
    return stats;
}

bool CanDuplicate(ItemTemplate const& item, std::optional<ItemStats> const& stats, uint32 armor)
{
    if (!stats || !armor || item.GetClass() != ITEM_CLASS_ARMOR || item.GetQuality() > ITEM_QUALITY_EPIC
        || item.GetSubClass() < ITEM_SUBCLASS_ARMOR_CLOTH || item.GetSubClass() > ITEM_SUBCLASS_ARMOR_PLATE
        || item.GetBaseItemLevel() < MIN_ITEM_LEVEL || item.GetBaseItemLevel() > MAX_ITEM_LEVEL
        || item.GetBaseRequiredLevel() < 0 || item.GetBonding() > BIND_ON_EQUIP || item.BasicData->IconFileDataID <= 0
        || item.BasicData->InventoryType != item.ExtendedData->InventoryType
        || std::ranges::any_of(stats->Attributes, [](int64 value) { return value < 0 || value > std::numeric_limits<int32>::max(); }))
        return false;

    switch (item.GetInventoryType())
    {
        case INVTYPE_HEAD:
        case INVTYPE_SHOULDERS:
        case INVTYPE_CHEST:
        case INVTYPE_WAIST:
        case INVTYPE_LEGS:
        case INVTYPE_FEET:
        case INVTYPE_WRISTS:
        case INVTYPE_HANDS:
        case INVTYPE_CLOAK:
        case INVTYPE_ROBE:
            break;
        default:
            return false;
    }

    auto const* modified = TransmogMgr::GetDefaultItemModifiedAppearance(item.GetId());
    auto const* appearance = modified ? sItemAppearanceStore.LookupEntry(modified->ItemAppearanceID) : nullptr;
    return appearance && appearance->ItemDisplayInfoID > 0;
}

using Clock = std::chrono::steady_clock;
constexpr auto GrantReceiptLifetime = std::chrono::minutes(30);
constexpr std::size_t MaxGrantCharacters = 512;
constexpr std::size_t MaxGrantsPerCharacter = 32;

struct GrantReceipt
{
    uint64 Nonce;
    uint32 Item;
    Clock::time_point Expires;
    CatalogReply Reply;
};

// Addon dispatch calls this on the world thread. Keep receipts through logout so
// a repeated packet for the same character does not create a second copy.
std::unordered_map<ObjectGuid, std::deque<GrantReceipt>> GrantReceipts;

void Expire(std::deque<GrantReceipt>& receipts, Clock::time_point now)
{
    while (!receipts.empty() && receipts.front().Expires <= now)
        receipts.pop_front();
}

CatalogReply StoreInBag(Player& player, uint32 itemId)
{
    ItemPosCountVec positions;
    if (player.CanStoreNewItem(NULL_BAG, NULL_SLOT, positions, itemId, 1) != EQUIP_ERR_OK || positions.empty())
        return { false, "INVENTORY_FULL" };

    Item* item = player.StoreNewItem(positions, itemId, true);
    if (!item)
        return { false, "GRANT_FAILED" };

    player.SendNewItem(item, 1, false, true);
    return { true, std::to_string(itemId) };
}
}

uint32 NaturalArmorDurability(uint8 subclass, uint8 slot, uint8 quality, uint16 level)
{
    if (slot >= MAX_INVTYPE || quality >= MAX_ITEM_QUALITY)
        return 0;
    return FillMaxDurability(ITEM_CLASS_ARMOR, subclass, slot, quality, level);
}

CatalogReply ReadItemDetail(Player const& player, std::string_view arguments, bool text)
{
    auto const id = ParseNumber<uint32>(arguments);
    if (!id || !*id)
        return { false, "BAD_REQUEST" };

    ItemTemplate const* item = sObjectMgr->GetItemTemplate(*id);
    if (!item)
        return { false, "NOT_FOUND" };
    if (text)
        return FlavorText(*item, player);

    auto const stats = ReadNativeStats(*item);
    uint32 const naturalArmor = item->GetArmor(item->GetBaseItemLevel());
    float const bonusArmor = item->GetClassicBonusArmor();
    double const armor = double(naturalArmor) + bonusArmor + (stats ? double(stats->ExtraArmor) : 0.0);
    uint32 const totalArmor = std::isfinite(armor) && armor >= 0.0 && armor <= std::numeric_limits<uint32>::max() ? uint32(armor) : naturalArmor;
    bool const supported = CanDuplicate(*item, stats, naturalArmor);
    std::string reply = Trinity::StringFormat("{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}", *id, supported ? *id : 0,
        std::max(0, int(item->ExtendedData->OverallQualityID)), item->GetSubClass(), std::max(0, int(item->ExtendedData->InventoryType)),
        item->GetBaseItemLevel(), std::max(0, item->GetBaseRequiredLevel()), unsigned(item->GetBonding()), item->MaxDurability,
        item->GetSellPrice(), totalArmor, std::max(0, item->BasicData->IconFileDataID), supported ? 1 : 0);
    for (std::size_t index = 0; index < ItemStats{}.Attributes.size(); ++index)
        reply.append("|").append(stats ? std::to_string(stats->Attributes[index]) : "-");
    return { true, std::move(reply) };
}

CatalogReply GrantItem(Player& player, std::string_view arguments)
{
    std::size_t const separator = arguments.find('|');
    if (separator == std::string_view::npos || arguments.size() - separator - 1 != 16)
        return { false, "BAD_REQUEST" };
    auto const itemId = ParseNumber<uint32>(arguments.substr(0, separator));
    auto const nonce = ParseNumber<uint64>(arguments.substr(separator + 1), 16);
    if (!itemId || !*itemId || !nonce)
        return { false, "BAD_REQUEST" };

    auto const now = Clock::now();
    auto character = GrantReceipts.find(player.GetGUID());
    if (character != GrantReceipts.end())
    {
        Expire(character->second, now);
        auto const receipt = std::ranges::find(character->second, *nonce, &GrantReceipt::Nonce);
        if (receipt != character->second.end())
            return receipt->Item == *itemId ? receipt->Reply : CatalogReply{ false, "GRANT_NONCE_MISMATCH" };
        if (character->second.size() >= MaxGrantsPerCharacter)
            return { false, "GRANT_LIMIT" };
    }

    if (!ItemCatalog::ContainsCustom(*itemId))
        return { false, "NOT_CUSTOM_ITEM" };
    if (!player.IsInWorld() || !sObjectMgr->GetItemTemplate(*itemId))
        return { false, "ITEM_NOT_READY" };

    if (character == GrantReceipts.end())
    {
        if (GrantReceipts.size() >= MaxGrantCharacters)
        {
            for (auto itr = GrantReceipts.begin(); itr != GrantReceipts.end();)
            {
                Expire(itr->second, now);
                if (itr->second.empty())
                    itr = GrantReceipts.erase(itr);
                else
                    ++itr;
            }
            if (GrantReceipts.size() >= MaxGrantCharacters)
                return { false, "GRANT_LIMIT" };
        }
        character = GrantReceipts.try_emplace(player.GetGUID()).first;
    }

    GrantReceipt& receipt = character->second.emplace_back(*nonce, *itemId, now + GrantReceiptLifetime, CatalogReply{ false, "GRANT_FAILED" });
    receipt.Reply = StoreInBag(player, *itemId);
    return receipt.Reply;
}
}
