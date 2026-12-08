#include "WoWEditorItemMaker.h"
#include "WoWEditorArmor.h"
#include "WoWEditorItemCatalog.h"
#include "WoWEditorItemNative.h"
#include "AsyncCallbackProcessor.h"
#include "DatabaseEnv.h"
#include "Player.h"
#include "StringFormat.h"
#include "WorldSession.h"
#include <algorithm>
#include <charconv>
#include <chrono>
#include <unordered_map>

namespace WoWEditor::ItemMaker
{
namespace
{
using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;

struct StagedText
{
    std::string Key;
    std::optional<std::string> Name;
    std::optional<std::string> Flavor;
    Clock::time_point Expires;
};

struct Receipt
{
    std::string Key;
    CatalogReply Reply;
    Clock::time_point Expires;
};

std::unordered_map<uint32, StagedText> Drafts;
std::unordered_map<uint32, Receipt> Receipts;
AsyncCallbackProcessor<QueryCallback> ReceiptQueries;
Clock::time_point NextSweep;

std::string_view Take(std::string_view& fields)
{
    std::size_t const end = fields.find('|');
    std::string_view const field = fields.substr(0, end);
    fields = end == std::string_view::npos ? std::string_view{} : fields.substr(end + 1);
    return field;
}

int Digit(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    return -1;
}

bool ValidKey(std::string_view key)
{
    return key.size() == 16 && std::ranges::all_of(key, [](char c) { return Digit(c) >= 0; });
}

std::optional<std::string> DecodeText(std::string_view input, std::size_t limit)
{
    if (input == "-")
        return std::string{};
    if (input.empty() || input.size() > 2 * limit || input.size() % 2)
        return std::nullopt;
    std::string result;
    result.reserve(input.size() / 2);
    for (std::size_t i = 0; i < input.size(); i += 2)
    {
        int const high = Digit(input[i]);
        int const low = Digit(input[i + 1]);
        if (high < 0 || low < 0)
            return std::nullopt;
        result += char(high * 16 + low);
    }
    return result;
}

template <typename T>
bool ParseUnsigned(std::string_view field, T& value)
{
    if (field.empty())
        return false;
    auto const [end, error] = std::from_chars(field.data(), field.data() + field.size(), value);
    return error == std::errc{} && end == field.data() + field.size();
}

bool ParseDraft(std::string_view fields, ArmorDraft& draft)
{
    auto const separators = std::ranges::count(fields, '|');
    if ((separators != 13 && separators != 14)
        || !ParseUnsigned(Take(fields), draft.Donor)
        || !ParseUnsigned(Take(fields), draft.Quality)
        || !ParseUnsigned(Take(fields), draft.Subclass)
        || !ParseUnsigned(Take(fields), draft.Slot)
        || !ParseUnsigned(Take(fields), draft.ItemLevel)
        || !ParseUnsigned(Take(fields), draft.RequiredLevel)
        || !ParseUnsigned(Take(fields), draft.Bonding))
        return false;

    std::string_view const durability = Take(fields);
    if (durability != "-")
    {
        uint16 value = 0;
        if (!ParseUnsigned(durability, value))
            return false;
        draft.Durability = value;
    }
    if (!ParseUnsigned(Take(fields), draft.SellPrice))
        return false;
    for (uint32& stat : draft.Attributes)
        if (!ParseUnsigned(Take(fields), stat))
            return false;
    return separators == 13 || ParseUnsigned(fields, draft.IconFileDataID);
}

CatalogReply Preview(std::string_view arguments)
{
    ArmorDraft draft;
    if (!ParseDraft(arguments, draft))
        return { false, "INVALID_ITEM_DRAFT" };
    draft.Name = "Draft";
    std::string error;
    auto const rows = CompileArmor(draft, error);
    if (!rows)
        return { false, std::move(error) };
    uint32 const durability = draft.Durability ? *draft.Durability
        : NaturalArmorDurability(draft.Subclass, draft.Slot, draft.Quality, rows->Sparse.ItemLevel);
    return { true, Trinity::StringFormat("{}|{}|{}", rows->Armor, rows->Basic.IconFileDataID, durability) };
}

CatalogReply StageText(uint32 account, std::string_view key, std::string_view arguments)
{
    std::string_view const part = Take(arguments);
    if (part != "N" && part != "F")
        return { false, "INVALID_ITEM_DRAFT" };
    auto value = DecodeText(arguments, part == "N" ? 64 : 96);
    if (!value)
        return { false, part == "N" ? "INVALID_NAME" : "INVALID_FLAVOR" };

    // A submit owns a complete copy. An identical text retry is safe while it runs.
    StagedText& stage = Drafts[account];
    if (Publishing(account, stage.Key))
    {
        auto const& previous = part == "N" ? stage.Name : stage.Flavor;
        if (stage.Key != key || previous != value)
            return { false, "PENDING" };
    }
    if (stage.Key != key)
        stage = StagedText{ std::string(key), {}, {}, {} };
    (part == "N" ? stage.Name : stage.Flavor) = std::move(value);
    stage.Expires = Clock::now() + 30min;
    return { true, std::string(key) };
}

CatalogReply Publish(uint32 account, std::string_view key, std::string_view arguments)
{
    ArmorDraft draft;
    if (!ParseDraft(arguments, draft))
        return { false, "INVALID_ITEM_DRAFT" };
    auto const stage = Drafts.find(account);
    if (stage == Drafts.end() || stage->second.Key != key || !stage->second.Name || !stage->second.Flavor)
        return { false, "ITEM_TEXT_REQUIRED" };
    draft.Name = *stage->second.Name;
    draft.Flavor = *stage->second.Flavor;

    return Submit(account, key, std::move(draft), [account, key = std::string(key)](CatalogReply reply)
    {
        // Preserve the completion even if the publishing player has left the world.
        auto const cacheFor = reply.Ok || reply.Value == "REQUEST_CONFLICT" ? 30min : 2s;
        Receipts.insert_or_assign(account, Receipt{ key, std::move(reply), Clock::now() + cacheFor });
    });
}

CatalogReply Status(uint32 account, std::string_view key)
{
    if (Publishing(account, key))
        return { false, "PENDING" };
    auto const existing = Receipts.find(account);
    if (existing != Receipts.end() && existing->second.Key == key && existing->second.Expires > Clock::now())
        return existing->second.Reply;

    Receipts.insert_or_assign(account, Receipt{ std::string(key), { false, "PENDING" }, Clock::now() + 30min });
    // The strict 16-digit hex key is stored as ASCII bytes in the durable ownership receipt.
    std::string const sql = Trinity::StringFormat("SELECT o.itemId FROM (SELECT 1) seed "
        "LEFT JOIN woweditor_item o ON o.creatorAccount = {} AND o.requestKey = '{}' AND o.origin = 0", account, key);
    ReceiptQueries.AddCallback(HotfixDatabase.AsyncQuery(sql.c_str())
        .WithCallback([account, key = std::string(key)](QueryResult result)
    {
        auto const receipt = Receipts.find(account);
        if (receipt == Receipts.end() || receipt->second.Key != key || receipt->second.Reply.Value != "PENDING")
            return;

        CatalogReply& reply = receipt->second.Reply;
        if (!result)
            reply = { false, "DATABASE_ERROR" };
        else if (result->Fetch()[0].IsNull())
            reply = { false, "NO_PUBLICATION" };
        else
        {
            uint32 const item = result->Fetch()[0].GetUInt32();
            reply = ItemCatalog::ContainsCustom(item) ? CatalogReply{ true, std::to_string(item) }
                : CatalogReply{ false, "PUBLICATION_INCOMPLETE" };
        }
        if (!reply.Ok)
            receipt->second.Expires = Clock::now() + 2s;
    }));
    return { false, "PENDING" };
}
}

CatalogReply Handle(Player& player, std::string_view operation, std::string_view arguments)
{
    if (operation == "ITEM_DETAIL" || operation == "ITEM_DETAIL_TEXT")
        return ReadItemDetail(player, arguments, operation == "ITEM_DETAIL_TEXT");
    if (operation == "ITEM_GRANT")
        return GrantItem(player, arguments);
    if (operation == "ITEM_PREVIEW")
        return Preview(arguments);

    uint32 const account = player.GetSession()->GetAccountId();
    std::string_view const key = Take(arguments);
    if (!ValidKey(key))
        return { false, "INVALID_REQUEST_KEY" };
    if (operation == "ITEM_TEXT")
        return StageText(account, key, arguments);
    if (operation == "ITEM_PUBLISH")
        return Publish(account, key, arguments);
    if (!arguments.empty())
        return { false, "INVALID_ITEM_DRAFT" };
    if (operation == "ITEM_PUBLISH_STATUS")
        return Status(account, key);
    if (operation == "ITEM_CANCEL")
    {
        if (Publishing(account, key))
            return { false, "PENDING" };
        auto const stage = Drafts.find(account);
        if (stage != Drafts.end() && stage->second.Key == key)
            Drafts.erase(stage);
        return { true, std::string(key) };
    }
    return { false, "UNKNOWN_OPERATION" };
}

void UpdateDrafts()
{
    ReceiptQueries.ProcessReadyCallbacks();
    auto const now = Clock::now();
    if (now < NextSweep)
        return;

    NextSweep = now + 1min;
    std::erase_if(Drafts, [now](auto const& entry) { return entry.second.Expires < now; });
    std::erase_if(Receipts, [now](auto const& entry) { return entry.second.Expires < now; });
}
}
