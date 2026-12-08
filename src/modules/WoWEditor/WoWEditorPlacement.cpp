#include "WoWEditorPlacement.h"
#include "WoWEditorCatalog.h"
#include "WoWEditorInspector.h"
#include "WoWEditorPersistence.h"
#include "Config.h"
#include "Creature.h"
#include "CryptoRandom.h"
#include "Log.h"
#include "Map.h"
#include "MapManager.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "PhasingHandler.h"
#include "Player.h"
#include "RBAC.h"
#include "StringFormat.h"
#include "TemporarySummon.h"
#include "WorldSession.h"
#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cmath>
#include <deque>
#include <memory>
#include <numbers>
#include <optional>
#include <unordered_map>
#include <variant>

namespace WoWEditor::Placement
{
namespace
{
using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;

constexpr auto PreviewLifetime = 5min;
constexpr auto PreviewNameTimeout = 3500ms;
constexpr auto DeleteLifetime = 30s;
constexpr auto ReceiptLifetime = 2min;
constexpr float PreviewDistance = 5.0f;
constexpr float MaxPreviewDistance = 150.0f;
constexpr float MaxDeleteDistance = 30.0f;
constexpr float MaxRaise = 10.0f;
constexpr float MaxFloorChange = 6.0f;
constexpr float Epsilon = 0.02f;
constexpr float RadiansPerDegree = std::numbers::pi_v<float> / 180.0f;
constexpr int32 MaxSideOrForwardTenths = 1000;
constexpr int32 MaxElevationTenths = 100;
constexpr std::array MoveSteps{ 0.1f, 0.5f, 1.0f, 5.0f };
constexpr std::array RotateSteps{ 5.0f, 15.0f, 45.0f };

enum class Direction { Forward, Back, Left, Right, Up, Down, Clockwise, Counterclockwise };
enum class MutationKind { Save, Delete };

struct Location
{
    Position Point;
    float Floor;
};

struct Context
{
    explicit Context(Player const& player) : MapId(player.GetMapId()), InstanceId(player.GetInstanceId()), Phase(player.GetPhaseShift()) { }

    bool Matches(Player const& player) const
    {
        if (player.GetMapId() != MapId || player.GetInstanceId() != InstanceId)
            return false;

        PhaseShift const& current = player.GetPhaseShift();
        return current.GetPersonalGuid() == Phase.GetPersonalGuid() &&
            std::ranges::equal(current.GetPhases(), Phase.GetPhases(), [](auto const& left, auto const& right)
            {
                return left.Id == right.Id && left.Flags == right.Flags;
            }) && std::ranges::equal(current.GetVisibleMapIds(), Phase.GetVisibleMapIds(), {},
                [](auto const& ref) { return ref.first; }, [](auto const& ref) { return ref.first; });
    }

    uint32 MapId;
    uint32 InstanceId;
    PhaseShift Phase;
};

struct StepAdjustment
{
    Direction Move;
    uint32 Step;
    bool operator==(StepAdjustment const&) const = default;
};

struct AbsoluteAdjustment
{
    int32 SideTenths;
    int32 ForwardTenths;
    int32 ElevationTenths;
    uint32 Degrees;
    bool operator==(AbsoluteAdjustment const&) const = default;
};

using AdjustmentRequest = std::variant<StepAdjustment, AbsoluteAdjustment>;

struct Adjustment
{
    uint32 PreviousRevision;
    AdjustmentRequest Request;
    Location Destination;
    uint64 SubmittedOnTick;
    std::optional<CatalogReply> Reply;
};

struct Preview
{
    std::string Token;
    ObjectGuid Guid;
    Context World;
    uint32 Entry;
    uint32 Display;
    uint32 RequestedDisplay;
    Location Current;
    Location Origin;
    Clock::time_point Expires;
    uint32 Revision = 1;
    std::optional<Adjustment> LastAdjustment;
    std::optional<Persistence::PreparedName> Name;
    Clock::time_point NameDeadline;
};

struct DeleteTarget
{
    std::string Token;
    ObjectGuid Guid;
    Context World;
    uint64 SpawnId;
    uint32 Entry;
    Position SpawnPoint;
    std::string Label;
    Clock::time_point Expires;
};

struct Receipt
{
    MutationKind Kind;
    std::string Token;
    uint32 Revision;
    std::optional<CatalogReply> Reply;
    Clock::time_point Expires;
    SpawnSaveOptions SaveOptions;
};

struct Session
{
    std::optional<Preview> ActivePreview;
    std::optional<DeleteTarget> PendingDelete;
    std::deque<Receipt> Receipts;
    std::string CanceledToken;
    Clock::time_point CancelReceiptExpires;
};

// Addon chat dispatch and this service's update run on the world thread.
std::unordered_map<ObjectGuid, Session> Sessions;
uint64 UpdateTick = 0;

CatalogReply Error(std::string_view code) { return { false, std::string(code) }; }

std::string FormatStatRange(std::optional<Stats::Range> const& range)
{
    return range ? Trinity::StringFormat("{}|{}", range->Minimum, range->Maximum) : "-|-";
}

std::string MakeToken()
{
    constexpr std::string_view Hex = "0123456789abcdef";
    std::string token;
    token.reserve(24);
    for (uint8 byte : Trinity::Crypto::GetRandomBytes<12>())
    {
        token.push_back(Hex[byte >> 4]);
        token.push_back(Hex[byte & 0x0F]);
    }
    return token;
}

template <typename Integer>
bool ReadNumber(std::string_view text, Integer& value)
{
    if (text.empty())
        return false;
    auto const [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    return error == std::errc{} && end == text.data() + text.size();
}

template <std::size_t Count>
std::optional<std::array<std::string_view, Count>> Split(std::string_view text)
{
    std::array<std::string_view, Count> fields;
    for (std::size_t index = 0; index < Count; ++index)
    {
        std::size_t const delimiter = text.find('|');
        if ((delimiter == std::string_view::npos) != (index == Count - 1))
            return std::nullopt;
        fields[index] = text.substr(0, delimiter);
        if (fields[index].empty())
            return std::nullopt;
        if (delimiter != std::string_view::npos)
            text.remove_prefix(delimiter + 1);
    }
    return fields;
}

CatalogReply ReadStats(Player const& player, std::string_view arguments)
{
    std::size_t const separator = arguments.find('|');
    uint32 entry;
    if (separator == std::string_view::npos || !ReadNumber(arguments.substr(0, separator), entry) || !entry)
        return Error("BAD_REQUEST");
    auto const overrides = ParseStatOverrides(arguments.substr(separator + 1));
    if (!overrides)
        return Error("BAD_REQUEST");
    if (!Persistence::CanSaveStats())
        return Error("STATS_UNAVAILABLE");

    Stats::Evaluation const stats = Stats::Evaluate(player, entry, *overrides);
    if (!stats.Error.empty())
        return Error(stats.Error);

    return { true, Trinity::StringFormat("{}|{}|{}|{}|{}|{}", entry, stats.Level.Minimum, stats.Level.Maximum,
        FormatStatRange(stats.Health), FormatStatRange(stats.Mana), FormatStatRange(stats.Armor)) };
}

CatalogReply ReadStatRanges(Player& player, Session const& session, bool stats, std::string_view arguments)
{
    if (!player.IsInWorld() || player.IsBeingTeleported())
        return Error("INVALID_CONTEXT");
    if (!Persistence::CanSaveStatRanges())
        return Error("STAT_RANGES_UNAVAILABLE");

    std::size_t const separator = arguments.find('|');
    uint32 entry;
    if (separator == std::string_view::npos || !ReadNumber(arguments.substr(0, separator), entry) || !entry)
        return Error("BAD_REQUEST");
    arguments.remove_prefix(separator + 1);

    uint32 areaId = player.GetAreaId();
    auto const separatorCount = std::ranges::count(arguments, '|');
    auto const draftSeparators = stats ? 3 : 2;
    if (separatorCount == draftSeparators + 2)
    {
        std::size_t const revisionSeparator = arguments.rfind('|');
        std::size_t const tokenSeparator = arguments.rfind('|', revisionSeparator - 1);
        auto const tail = Split<2>(arguments.substr(tokenSeparator + 1));
        uint32 revision;
        if (!tail || !ReadNumber((*tail)[1], revision))
            return Error("BAD_REQUEST");
        if (!session.ActivePreview || session.ActivePreview->Token != (*tail)[0] || session.ActivePreview->Entry != entry)
            return Error("STALE_PREVIEW");
        Preview const& preview = *session.ActivePreview;
        if (preview.Revision != revision)
            return Error("STALE_REVISION");
        areaId = player.GetMap()->GetAreaId(player.GetPhaseShift(), preview.Current.Point);
        arguments = arguments.substr(0, tokenSeparator);
    }
    else if (separatorCount != draftSeparators)
        return Error("BAD_REQUEST");

    if (!stats)
    {
        auto const fields = Split<3>(arguments);
        if (!fields)
            return Error("BAD_REQUEST");
        auto options = ParseLevelOverride((*fields)[0]);
        uint32 speed = 0, level = 0;
        if (!options || ((*fields)[1] != "-" && !ReadNumber((*fields)[1], speed)) || ((*fields)[2] != "-" && !ReadNumber((*fields)[2], level)))
            return Error("BAD_REQUEST");
        if ((*fields)[1] != "-")
            options->MeleeAttackTimeMs = speed;
        if ((*fields)[2] != "-" && (!level || level > Stats::Overrides::MaxLevel))
            return Error("INVALID_LEVEL");
        std::optional<uint32> const sample = (*fields)[2] == "-" ? std::nullopt : std::optional{ level };
        return Inspector::ReadCombatRange(player, entry, *options, sample, areaId, true);
    }

    auto const overrides = ParseStatOverrides(arguments, true);
    if (!overrides)
        return Error("BAD_REQUEST");
    Stats::Evaluation const result = Stats::EvaluateEndpoints(player, entry, *overrides, areaId);
    if (!result.Error.empty())
        return Error(result.Error);
    return { true, Trinity::StringFormat("{}|{}|{}|{}|{}|{}", entry, result.Level.Minimum, result.Level.Maximum,
        FormatStatRange(result.Health), FormatStatRange(result.Mana), FormatStatRange(result.Armor)) };
}

bool CanUseEditor(Player const& player)
{
    WorldSession* session = player.GetSession();
    return session && session->GetSecurity() >= SEC_GAMEMASTER && session->HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD);
}

bool HasPermission(Player const& player, uint32 permission)
{
    WorldSession* session = player.GetSession();
    return session && session->HasPermission(permission);
}

bool HasWorldContext(Player const& player)
{
    return player.IsInWorld() && player.IsAlive() && !player.IsBeingTeleported() && !player.IsInCombat() &&
        !player.IsInFlight() && !player.GetTransport() && !player.GetVehicle() && Persistence::IsSupportedMap(*player.GetMap());
}

bool CanPreview(Player const& player)
{
    // The core's private owner visibility also admits other members of the owner's group.
    return HasWorldContext(player) && !player.GetGroup() && HasPermission(player, rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP);
}

bool HasPersistablePhase(Player const& player)
{
    PhaseShift const& phase = player.GetPhaseShift();
    return phase.GetPersonalGuid().IsEmpty() && phase.GetVisibleMapIds().empty() &&
        std::ranges::all_of(phase.GetPhases(), [](PhaseShift::PhaseRef const& ref)
        {
            return ref.Id == DEFAULT_PHASE && !ref.IsPersonal();
        });
}

bool IsValidLocation(Player const& player, Position const& pos)
{
    return MapManager::IsValidMapCoord(player.GetMapId(), pos) &&
        player.GetExactDist(pos) <= MaxPreviewDistance && player.GetMap()->IsGridLoaded(pos) &&
        player.IsWithinLOS(pos.GetPositionX(), pos.GetPositionY(), pos.GetPositionZ() + 1.0f);
}

std::optional<Location> AtFloor(Player const& player, Position point, float floor, float offset)
{
    point.Relocate(point.GetPositionX(), point.GetPositionY(), floor + offset, point.GetOrientation());
    if (!IsValidLocation(player, point))
        return std::nullopt;
    return Location{ point, floor };
}

std::optional<Location> WithFloor(Player const& player, Position point, float offset = 0.0f)
{
    if (!MapManager::IsValidMapCoord(player.GetMapId(), point))
        return std::nullopt;

    float const floor = player.GetMapHeight(point.GetPositionX(), point.GetPositionY(), point.GetPositionZ(), true, MaxFloorChange);
    if (!std::isfinite(floor) || floor <= INVALID_HEIGHT || std::abs(floor - point.GetPositionZ()) > MaxFloorChange)
        return std::nullopt;

    return AtFloor(player, point, floor, offset);
}

bool MatchesPosition(Position const& actual, Position const& expected)
{
    return actual.GetExactDistSq(expected) <= Epsilon * Epsilon &&
        std::abs(std::remainder(actual.GetOrientation() - expected.GetOrientation(), 2.0f * std::numbers::pi_v<float>)) <= 0.005f;
}

bool MatchesExactPosition(Position const& actual, Position const& expected)
{
    return actual.GetPositionX() == expected.GetPositionX() && actual.GetPositionY() == expected.GetPositionY() &&
        actual.GetPositionZ() == expected.GetPositionZ() && actual.GetOrientation() == expected.GetOrientation();
}

TempSummon* FindPreview(Preview const& preview, ObjectGuid const& owner)
{
    Map* map = sMapMgr->FindMap(preview.World.MapId, preview.World.InstanceId);
    Creature* creature = map ? map->GetCreature(preview.Guid) : nullptr;
    return creature && creature->IsInWorld() && creature->GetPrivateObjectOwner() == owner ? creature->ToTempSummon() : nullptr;
}

void DestroyPreview(Session& session, ObjectGuid const& owner)
{
    if (!session.ActivePreview)
        return;
    if (TempSummon* summon = FindPreview(*session.ActivePreview, owner))
        summon->UnSummon();
    session.ActivePreview.reset();
}

CatalogReply PreviewReply(Preview const& preview)
{
    Position const& point = preview.Current.Point;
    return { true, Trinity::StringFormat("{}|{}|{}|{}|{:.3f}|{:.3f}|{:.3f}|{:.2f}", preview.Token,
        preview.Revision, preview.Entry, preview.Display, point.GetPositionX(), point.GetPositionY(), point.GetPositionZ(),
        point.GetOrientation() / RadiansPerDegree) };
}

std::string_view SetPreviewName(Player& player, Preview& preview, TempSummon& marker, std::optional<std::string> const& name)
{
    int32 recordId = 0;
    if (name)
    {
        if (!Persistence::CanSaveName())
            return "NAME_UNAVAILABLE";

        WorldSession& owner = *player.GetSession();
        if (!preview.Name || preview.Name->Text != *name)
        {
            auto prepared = Persistence::PrepareName(*name, owner);
            if (!prepared)
                return "NAME_ID_EXHAUSTED";
            preview.Name = std::move(prepared);
            preview.NameDeadline = Clock::now() + PreviewNameTimeout;
            TC_LOG_DEBUG("scripts.woweditor", "Prepared preview name record {} for creature entry {}", preview.Name->RecordId, preview.Entry);
        }
        recordId = preview.Name->RecordId;
        // The available-hotfix announcement alone does not deliver the name record.
        if (!owner.HasDeliveredCreatureSpawnNameHotfix(recordId))
        {
            if (Clock::now() < preview.NameDeadline)
                return "PENDING";
            TC_LOG_DEBUG("scripts.woweditor", "Timed out waiting for preview name record {} for creature entry {}", recordId, preview.Entry);
            preview.Name.reset();
            return "NAME_HOTFIX_TIMEOUT";
        }
    }
    else
        preview.Name.reset();

    auto field = marker.m_values.ModifyValue(&Unit::m_unitData).ModifyValue(&UF::UnitData::SpellOverrideNameID);
    if (UF::SetUpdateFieldValue(field, int32{ recordId }))
    {
        marker.ForceUpdateFieldChange(field);
        TC_LOG_DEBUG("scripts.woweditor", "Updated preview name record to {} for creature entry {}", recordId, preview.Entry);
    }
    return {};
}

TempSummon* CreateMarker(Player& player, Position const& pos, CreatureTemplate const& appearance, CreatureModel const& model)
{
    CreatureTemplate const* marker = sObjectMgr->GetCreatureTemplate(VISUAL_WAYPOINT);
    if (!marker || !(marker->flags_extra & CREATURE_FLAG_EXTRA_TRIGGER) || marker->ScriptID || marker->VehicleId || marker->npcflag ||
        !marker->GossipMenuIds.empty() || (!marker->AIName.empty() && marker->AIName != "NullCreatureAI") ||
        std::ranges::any_of(marker->spells, [](uint32 spell) { return spell != 0; }))
        return nullptr;

    CreatureAddon const* addon = sObjectMgr->GetCreatureTemplateAddon(VISUAL_WAYPOINT);
    if (addon && (addon->PathId || addon->mount || !addon->auras.empty()))
        return nullptr;

    auto const starters = sObjectMgr->GetCreatureQuestRelations(VISUAL_WAYPOINT);
    auto const enders = sObjectMgr->GetCreatureQuestInvolvedRelations(VISUAL_WAYPOINT);
    if (starters.begin() != starters.end() || enders.begin() != enders.end())
        return nullptr;

    Map* map = player.GetMap();
    // The waypoint template, not the selected NPC, supplies the runtime behavior.
    auto summon = std::make_unique<TempSummon>(nullptr, &player, false);
    if (!summon->Create(map->GenerateLowGuid<HighGuid::Creature>(), map, VISUAL_WAYPOINT, pos, nullptr, 0, true))
        return nullptr;
    if (summon->GetZoneScript())
    {
        summon->CleanupsBeforeDelete();
        return nullptr;
    }

    PhasingHandler::InheritPhaseShift(summon.get(), &player);
    summon->SetPrivateObjectOwner(player.GetGUID());
    summon->SetHomePosition(pos);
    summon->InitStats(nullptr, PreviewLifetime);
    summon->SetTempSummonType(TEMPSUMMON_TIMED_DESPAWN);
    summon->SetDefaultMovementType(IDLE_MOTION_TYPE);
    summon->ReplaceAllNpcFlags(UNIT_NPC_FLAG_NONE);
    summon->ReplaceAllNpcFlags2(UNIT_NPC_FLAG_2_NONE);
    summon->SetReactState(REACT_PASSIVE);
    summon->SetIsCombatDisallowed(true);
    summon->SetImmuneToAll(true);
    summon->SetUninteractible(true);
    summon->SetUnitFlag(UNIT_FLAG_NON_ATTACKABLE);
    summon->SetFloating(true);
    summon->SetAppearanceVisibleToSummoner(appearance.Entry, model.CreatureDisplayID);
    summon->SetDisplayId(model.CreatureDisplayID, true);
    float const scale = appearance.scale * model.DisplayScale / summon->GetDisplayScale();
    if (std::isfinite(scale) && scale > 0.0f)
        summon->SetObjectScale(scale);

    if (!map->AddToMap(summon->ToCreature()))
    {
        summon->CleanupsBeforeDelete();
        return nullptr;
    }
    return summon.release();
}

CatalogReply Start(Player& player, Session& session, std::string_view arguments)
{
    std::size_t const first = arguments.find('|');
    std::size_t const nameSeparator = first == std::string_view::npos ? first : arguments.find('|', first + 1);
    auto const fields = Split<2>(arguments.substr(0, nameSeparator));
    uint32 entry, display;
    if (!fields || !ReadNumber((*fields)[0], entry) || !entry || !ReadNumber((*fields)[1], display))
        return Error("BAD_REQUEST");
    auto const name = nameSeparator == std::string_view::npos ? std::nullopt : ParseCreatureName(arguments.substr(nameSeparator + 1));
    if (nameSeparator != std::string_view::npos && !name)
        return Error("INVALID_NAME");

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
    if (!creature || entry == VISUAL_WAYPOINT || creature->VehicleId || (creature->flags_extra & CREATURE_FLAG_EXTRA_TRIGGER))
        return Error("INVALID_TEMPLATE");

    auto const model = std::ranges::find_if(creature->Models, [display](CreatureModel const& value)
    {
        return (!display || value.CreatureDisplayID == display) && Catalog::IsVisibleDisplayID(value.CreatureDisplayID);
    });
    if (model == creature->Models.end())
        return Error("INVALID_DISPLAY");

    if (!session.ActivePreview)
    {
        Position const front = player.GetFirstCollisionPosition(PreviewDistance, 0.0f);
        auto const location = WithFloor(player, front);
        if (!location || player.GetExactDist2d(location->Point) < 1.0f)
            return Error("NO_SAFE_POSITION");

        TempSummon* marker = CreateMarker(player, location->Point, *creature, *model);
        if (!marker)
            return Error("PREVIEW_FAILED");

        session.ActivePreview = Preview{ MakeToken(), marker->GetGUID(), Context(player), entry,
            model->CreatureDisplayID, display, *location, *location, Clock::now() + PreviewLifetime, 1, {}, {}, {} };
    }

    Preview& preview = *session.ActivePreview;
    if (preview.Entry != entry || preview.RequestedDisplay != display)
        return Error("PREVIEW_ACTIVE");
    if (name)
    {
        TempSummon* marker = FindPreview(preview, player.GetGUID());
        if (!marker)
        {
            session.ActivePreview.reset();
            return Error("PREVIEW_LOST");
        }
        if (std::string_view const error = SetPreviewName(player, preview, *marker, name); !error.empty())
        {
            if (error != "PENDING")
                DestroyPreview(session, player.GetGUID());
            return Error(error);
        }
    }
    return PreviewReply(preview);
}

CatalogReply RenamePreview(Player& player, Session& session, std::string_view arguments)
{
    auto const fields = Split<2>(arguments);
    if (!fields)
        return Error("BAD_REQUEST");
    if (!session.ActivePreview || session.ActivePreview->Token != (*fields)[0])
        return Error("STALE_PREVIEW");

    std::string_view const encoded = (*fields)[1];
    auto const name = encoded == "-" ? std::nullopt : ParseCreatureName(encoded);
    if (encoded != "-" && !name)
        return Error("INVALID_NAME");
    Preview& preview = *session.ActivePreview;
    TempSummon* marker = FindPreview(preview, player.GetGUID());
    if (!marker)
    {
        session.ActivePreview.reset();
        return Error("PREVIEW_LOST");
    }

    if (std::string_view const error = SetPreviewName(player, preview, *marker, name); !error.empty())
        return Error(error);
    return { true, "NAME_READY" };
}

std::optional<Direction> ReadDirection(std::string_view value)
{
    static constexpr std::array names{ "FWD", "BACK", "LEFT", "RIGHT", "UP", "DOWN", "CW", "CCW" };
    auto const found = std::ranges::find(names, value);
    if (found == names.end())
        return std::nullopt;
    return static_cast<Direction>(found - names.begin());
}

bool IsRotation(Direction direction) { return direction == Direction::Clockwise || direction == Direction::Counterclockwise; }

std::optional<Location> ApplyAdjustment(Player const& player, Preview const& preview, StepAdjustment const& adjustment)
{
    Direction const direction = adjustment.Move;
    uint32 const step = adjustment.Step;
    Location destination = preview.Current;
    Position& point = destination.Point;
    if (IsRotation(direction))
    {
        float const angle = RotateSteps[step - 1] * RadiansPerDegree;
        point.SetOrientation(point.GetOrientation() + (direction == Direction::Clockwise ? -angle : angle));
        return IsValidLocation(player, point) ? std::optional(destination) : std::nullopt;
    }

    float const amount = MoveSteps[step - 1];
    if (direction == Direction::Up || direction == Direction::Down)
    {
        float const z = point.GetPositionZ() + (direction == Direction::Up ? amount : -amount);
        if (z < destination.Floor - 0.001f || z > destination.Floor + MaxRaise)
            return std::nullopt;
        point.Relocate(point.GetPositionX(), point.GetPositionY(), std::max(z, destination.Floor), point.GetOrientation());
        return IsValidLocation(player, point) ? std::optional(destination) : std::nullopt;
    }

    constexpr std::array AngleOffsets{ 0.0f, std::numbers::pi_v<float>,
        std::numbers::pi_v<float> / 2.0f, -std::numbers::pi_v<float> / 2.0f };
    float const angle = preview.Origin.Point.GetOrientation() + AngleOffsets[static_cast<std::size_t>(direction)];
    return WithFloor(player, Position(point.GetPositionX() + amount * std::cos(angle),
        point.GetPositionY() + amount * std::sin(angle), destination.Floor, point.GetOrientation()),
        point.GetPositionZ() - destination.Floor);
}

std::optional<AbsoluteAdjustment> ReadAbsoluteAdjustment(std::array<std::string_view, 6> const& fields)
{
    AbsoluteAdjustment adjustment{};
    if (!ReadNumber(fields[2], adjustment.SideTenths) || !ReadNumber(fields[3], adjustment.ForwardTenths) ||
        !ReadNumber(fields[4], adjustment.ElevationTenths) || !ReadNumber(fields[5], adjustment.Degrees) ||
        adjustment.SideTenths < -MaxSideOrForwardTenths || adjustment.SideTenths > MaxSideOrForwardTenths ||
        adjustment.ForwardTenths < -MaxSideOrForwardTenths || adjustment.ForwardTenths > MaxSideOrForwardTenths ||
        adjustment.ElevationTenths < 0 || adjustment.ElevationTenths > MaxElevationTenths ||
        adjustment.Degrees > 360)
        return std::nullopt;

    adjustment.Degrees %= 360;
    return adjustment;
}

struct AbsoluteTarget
{
    Position Point;
    std::optional<float> KnownFloor;
};

AbsoluteTarget GetAbsoluteTarget(Location const& origin, Location const& current, AbsoluteAdjustment const& adjustment)
{
    Position target = origin.Point;
    // Position offsets are forward and left relative to the origin's facing.
    target.RelocateOffset(Position(adjustment.ForwardTenths / 10.0f, -adjustment.SideTenths / 10.0f,
        0.0f, adjustment.Degrees * RadiansPerDegree));
    if (!adjustment.SideTenths && !adjustment.ForwardTenths)
        return { target, origin.Floor };

    if (target.GetExactDist2dSq(current.Point) <= Epsilon * Epsilon)
    {
        // The marker can differ slightly from a requested XY after relocation.
        // Turning or changing clearance should keep that confirmed XY.
        target.Relocate(current.Point.GetPositionX(), current.Point.GetPositionY());
        return { target, current.Floor };
    }

    target.Relocate(target.GetPositionX(), target.GetPositionY(), current.Floor);
    return { target, std::nullopt };
}

std::optional<Location> ApplyAdjustment(Player const& player, Preview const& preview, AbsoluteAdjustment const& adjustment)
{
    AbsoluteTarget target = GetAbsoluteTarget(preview.Origin, preview.Current, adjustment);
    float const clearance = adjustment.ElevationTenths / 10.0f;
    if (target.KnownFloor)
        return AtFloor(player, target.Point, *target.KnownFloor, clearance);

    // A coalesced slider move can rise above the downward height probe used by a short step.
    // Seed it from uphill terrain only when the confirmed floor is already on the terrain surface.
    Map* map = player.GetMap();
    if (!MapManager::IsValidMapCoord(player.GetMapId(), target.Point) || !map->IsGridLoaded(target.Point))
        return std::nullopt;
    PhaseShift const& phase = player.GetPhaseShift();
    Position const& current = preview.Current.Point;
    float const terrain = map->GetGridHeight(phase, target.Point.GetPositionX(), target.Point.GetPositionY());
    float const rise = terrain - preview.Current.Floor;
    if (rise > Z_OFFSET_FIND_HEIGHT && rise <= MaxFloorChange &&
        std::abs(map->GetGridHeight(phase, current.GetPositionX(), current.GetPositionY()) - preview.Current.Floor) <= Epsilon)
        target.Point.Relocate(target.Point.GetPositionX(), target.Point.GetPositionY(), terrain);

    auto location = WithFloor(player, target.Point, clearance);
    if (location && std::abs(location->Floor - preview.Current.Floor) > MaxFloorChange)
        return std::nullopt;
    return location;
}

void AcknowledgeAdjustment(TempSummon& marker, Preview& preview, Adjustment& adjustment)
{
    preview.Current = { marker.GetPosition(), adjustment.Destination.Floor };
    ++preview.Revision;
    marker.SetHomePosition(preview.Current.Point);
    adjustment.Reply = PreviewReply(preview);
}

CatalogReply BeginAdjustment(Player& player, Session& session, std::string_view token, uint32 revision, AdjustmentRequest const& request)
{
    if (!session.ActivePreview || session.ActivePreview->Token != token)
        return Error("STALE_PREVIEW");
    Preview& preview = *session.ActivePreview;
    if (preview.LastAdjustment)
    {
        Adjustment const& last = *preview.LastAdjustment;
        if (last.PreviousRevision == revision && last.Request == request)
            return last.Reply.value_or(Error("PENDING"));
        if (!last.Reply)
            return Error("BUSY");
    }
    if (revision != preview.Revision)
        return Error("STALE_REVISION");

    TempSummon* marker = FindPreview(preview, player.GetGUID());
    if (!marker)
        return Error("PREVIEW_LOST");
    auto const destination = std::visit([&](auto const& value) { return ApplyAdjustment(player, preview, value); }, request);
    if (!destination || !marker->IsWithinLOS(destination->Point.GetPositionX(), destination->Point.GetPositionY(),
        destination->Point.GetPositionZ() + 1.0f))
        return Error("NO_SAFE_POSITION");

    preview.LastAdjustment = Adjustment{ revision, request, *destination, UpdateTick, {} };
    if (std::holds_alternative<AbsoluteAdjustment>(request) && MatchesExactPosition(*marker, destination->Point))
    {
        AcknowledgeAdjustment(*marker, preview, *preview.LastAdjustment);
        return *preview.LastAdjustment->Reply;
    }

    marker->NearTeleportTo(destination->Point);
    return Error("PENDING");
}

CatalogReply Adjust(Player& player, Session& session, std::string_view arguments)
{
    auto const fields = Split<4>(arguments);
    uint32 revision, step;
    if (!fields || !ReadNumber((*fields)[1], revision) || !ReadNumber((*fields)[3], step))
        return Error("BAD_REQUEST");
    auto const direction = ReadDirection((*fields)[2]);
    if (!direction || !step || step > (IsRotation(*direction) ? RotateSteps.size() : MoveSteps.size()))
        return Error("BAD_REQUEST");

    return BeginAdjustment(player, session, (*fields)[0], revision, StepAdjustment{ *direction, step });
}

CatalogReply Set(Player& player, Session& session, std::string_view arguments)
{
    auto const fields = Split<6>(arguments);
    uint32 revision;
    if (!fields || !ReadNumber((*fields)[1], revision))
        return Error("BAD_REQUEST");
    auto const adjustment = ReadAbsoluteAdjustment(*fields);
    if (!adjustment)
        return Error("BAD_REQUEST");

    return BeginAdjustment(player, session, (*fields)[0], revision, *adjustment);
}

CatalogReply Cancel(Player& player, Session& session, std::string_view arguments)
{
    auto const fields = Split<1>(arguments);
    if (!fields)
        return Error("BAD_REQUEST");
    if (!session.CanceledToken.empty() && session.CanceledToken == (*fields)[0])
        return { true, "CANCELED" };
    if (!session.ActivePreview || session.ActivePreview->Token != (*fields)[0])
        return Error("STALE_PREVIEW");
    session.CanceledToken = session.ActivePreview->Token;
    session.CancelReceiptExpires = Clock::now() + ReceiptLifetime;
    DestroyPreview(session, player.GetGUID());
    return { true, "CANCELED" };
}

Receipt* FindReceipt(Session& session, MutationKind kind, std::string_view token, uint32 revision = 0)
{
    auto const found = std::ranges::find_if(session.Receipts, [&](Receipt const& receipt)
    {
        return receipt.Kind == kind && receipt.Token == token && receipt.Revision == revision;
    });
    return found == session.Receipts.end() ? nullptr : &*found;
}

bool MutationPending(Session const& session)
{
    return std::ranges::any_of(session.Receipts, [](Receipt const& receipt) { return !receipt.Reply; });
}

CatalogReply PersistenceReply(Persistence::Result const& result)
{
    switch (result.Outcome)
    {
        case Persistence::Status::Success:
            return { true, std::to_string(result.SpawnId) };
        case Persistence::Status::Invalid:
            return Error(result.Rejection.empty() ? "INVALID_CONTEXT" : result.Rejection);
        case Persistence::Status::Busy:
            return Error("BUSY");
        case Persistence::Status::DatabaseError:
            return Error("DATABASE_ERROR");
        case Persistence::Status::SavedWithoutLiveSpawn:
            return { false, Trinity::StringFormat("SAVED_WITHOUT_LIVE_SPAWN|{}", result.SpawnId) };
        case Persistence::Status::DeletedWithCleanupError:
            return { false, Trinity::StringFormat("DELETED_WITH_CLEANUP_ERROR|{}", result.SpawnId) };
        case Persistence::Status::SaveUnconfirmed:
            return { false, Trinity::StringFormat("SAVE_UNCONFIRMED|{}", result.SpawnId) };
        case Persistence::Status::DeleteUnconfirmed:
            return { false, Trinity::StringFormat("DELETE_UNCONFIRMED|{}", result.SpawnId) };
    }
    return Error("DATABASE_ERROR");
}

Persistence::Callback BeginMutation(Player const& player, Session& session, MutationKind kind, std::string token,
    uint32 revision = 0, SpawnSaveOptions const& saveOptions = {})
{
    constexpr std::size_t MaxReceipts = 8;
    if (session.Receipts.size() == MaxReceipts)
        session.Receipts.pop_front();
    session.Receipts.push_back({ kind, token, revision, {}, {}, saveOptions });

    return [owner = player.GetGUID(), kind, token = std::move(token), revision](Persistence::Result result)
    {
        auto const found = Sessions.find(owner);
        if (found == Sessions.end())
            return;
        Session& session = found->second;
        if (Receipt* receipt = FindReceipt(session, kind, token, revision))
        {
            receipt->Reply = PersistenceReply(result);
            receipt->Expires = Clock::now() + ReceiptLifetime;
        }
        if (kind == MutationKind::Save && (result.Outcome == Persistence::Status::Success ||
            result.Outcome == Persistence::Status::SavedWithoutLiveSpawn || result.Outcome == Persistence::Status::SaveUnconfirmed) &&
            session.ActivePreview && session.ActivePreview->Token == token)
            DestroyPreview(session, owner);
    };
}

CatalogReply Save(Player& player, Session& session, std::string_view arguments)
{
    std::size_t const firstSeparator = arguments.find('|');
    std::size_t const statSeparator = firstSeparator == std::string_view::npos ? firstSeparator : arguments.find('|', firstSeparator + 1);
    auto const fields = Split<2>(arguments.substr(0, statSeparator));
    auto const options = statSeparator == std::string_view::npos ? std::optional{ SpawnSaveOptions{} } :
        ParseSpawnSaveOptions(arguments.substr(statSeparator + 1));
    uint32 revision;
    if (!fields || !options || !ReadNumber((*fields)[1], revision))
        return Error("BAD_REQUEST");
    if (options->RespawnSeconds && !IsValidRespawnSeconds(*options->RespawnSeconds))
        return Error("INVALID_RESPAWN_TIME");
    if (options->CorpseDecaySeconds && !CreatureSpawnStatOverrides::IsValidCorpseDecaySeconds(*options->CorpseDecaySeconds))
        return Error("INVALID_CORPSE_DECAY");
    std::string_view const token = (*fields)[0];
    if (Receipt const* receipt = FindReceipt(session, MutationKind::Save, token, revision))
    {
        if (receipt->SaveOptions.Overrides != options->Overrides)
            return Error("SAVE_STATS_CHANGED");
        if (receipt->SaveOptions.RespawnSeconds != options->RespawnSeconds)
            return Error("SAVE_RESPAWN_CHANGED");
        if (receipt->SaveOptions.CorpseDecaySeconds != options->CorpseDecaySeconds)
            return Error("SAVE_CORPSE_CHANGED");
        if (receipt->SaveOptions.Name != options->Name)
            return Error("SAVE_NAME_CHANGED");
        return receipt->Reply.value_or(Error("PENDING"));
    }
    if (!CanPreview(player))
        return Error("INVALID_CONTEXT");
    if (!HasPersistablePhase(player))
        return Error("PHASE_UNSUPPORTED");
    if (MutationPending(session))
        return Error("BUSY");
    if (!session.ActivePreview || session.ActivePreview->Token != token)
        return Error("STALE_PREVIEW");
    Preview& preview = *session.ActivePreview;
    if (preview.Revision != revision)
        return Error("STALE_REVISION");
    if (preview.LastAdjustment && !preview.LastAdjustment->Reply)
        return Error("BUSY");

    TempSummon* marker = FindPreview(preview, player.GetGUID());
    if (!marker || !MatchesPosition(*marker, preview.Current.Point))
        return Error("PREVIEW_LOST");
    if (!IsValidLocation(player, preview.Current.Point))
        return Error("NO_SAFE_POSITION");
    if (options->CorpseDecaySeconds && !Persistence::CanSaveCorpseDecay())
        return Error("CORPSE_UNAVAILABLE");
    if (options->Overrides.HasMeleeOverrides() && !Persistence::CanSaveCombat())
        return Error("COMBAT_UNAVAILABLE");
    uint32 const entry = preview.Entry;
    uint32 const display = preview.RequestedDisplay;
    Position const position = preview.Current.Point;
    if (std::string_view error = Stats::Validate(options->Overrides); !error.empty())
        return Error(error);
    if (options->Overrides.HasRangeOverrides() && !Persistence::CanSaveStatRanges())
        return Error("STAT_RANGES_UNAVAILABLE");
    if (options->Overrides.HasLevelOverride() || options->Overrides.HasHealthOverride() || options->Overrides.HasManaOverride() || options->Overrides.HasArmorOverride())
    {
        if (!Persistence::CanSaveStats())
            return Error("STATS_UNAVAILABLE");
        uint32 const areaId = player.GetMap()->GetAreaId(player.GetPhaseShift(), position);
        Stats::Evaluation const stats = Stats::EvaluateEndpoints(player, entry, options->Overrides, areaId);
        if (!stats.Error.empty())
            return Error(stats.Error);
    }
    if (std::string_view const error = SetPreviewName(player, preview, *marker, options->Name); !error.empty())
        return Error(error);
    Persistence::Save(entry, display, *player.GetMap(), position, options->Overrides, options->RespawnSeconds, options->CorpseDecaySeconds,
        preview.Name, BeginMutation(player, session, MutationKind::Save, std::string(token), revision, *options));
    return FindReceipt(session, MutationKind::Save, token, revision)->Reply.value_or(Error("PENDING"));
}

std::string_view GetSelectionDeleteRejection(Player const& player, Creature const& creature)
{
    if (!creature.IsInWorld() || creature.GetMap() != player.GetMap())
        return "DELETE_MAP";
    if (!player.InSamePhase(&creature))
        return "DELETE_PHASED";
    if (player.GetExactDist(creature) > MaxDeleteDistance)
        return "DELETE_DISTANCE";
    return Persistence::GetDeleteRejection(creature);
}

CatalogReply StageDelete(Player& player, Session& session, std::string_view arguments)
{
    if (!arguments.empty())
        return Error("BAD_REQUEST");
    if (MutationPending(session))
        return Error("BUSY");

    Unit* selected = player.GetSelectedUnit();
    Creature* creature = selected ? selected->ToCreature() : nullptr;
    if (!creature)
        return Error("SELECT_PERSISTENT_CREATURE");
    if (std::string_view const rejection = GetSelectionDeleteRejection(player, *creature); !rejection.empty())
        return Error(rejection);
    CreatureData const* data = creature->GetCreatureData();

    if (!session.PendingDelete || session.PendingDelete->Guid != creature->GetGUID() ||
        !MatchesPosition(session.PendingDelete->SpawnPoint, data->spawnPoint))
        session.PendingDelete = DeleteTarget{ MakeToken(), creature->GetGUID(), Context(player), creature->GetSpawnId(),
            creature->GetEntry(), data->spawnPoint, ClipField(creature->GetNameForLocaleIdx(player.GetSession()->GetSessionDbLocaleIndex()), 96),
            Clock::now() + DeleteLifetime };

    DeleteTarget const& target = *session.PendingDelete;
    return { true, Trinity::StringFormat("{}|{}|{}|{}|{:.3f}|{:.3f}|{:.3f}|{}", target.Token, target.SpawnId,
        target.Entry, target.World.MapId, target.SpawnPoint.GetPositionX(), target.SpawnPoint.GetPositionY(),
        target.SpawnPoint.GetPositionZ(), target.Label) };
}

CatalogReply ConfirmDelete(Player& player, Session& session, std::string_view arguments)
{
    auto const fields = Split<1>(arguments);
    if (!fields)
        return Error("BAD_REQUEST");
    std::string_view const token = (*fields)[0];
    if (Receipt const* receipt = FindReceipt(session, MutationKind::Delete, token))
        return receipt->Reply.value_or(Error("PENDING"));
    if (!HasWorldContext(player))
        return Error("INVALID_CONTEXT");
    if (MutationPending(session))
        return Error("BUSY");
    if (!session.PendingDelete || session.PendingDelete->Token != token)
        return Error("STALE_DELETE");

    DeleteTarget target = std::move(*session.PendingDelete);
    session.PendingDelete.reset();
    Creature* creature = player.GetMap()->GetCreature(target.Guid);
    CreatureData const* data = creature ? creature->GetCreatureData() : nullptr;
    if (!data || player.GetSelectedUnit() != creature || creature->GetSpawnId() != target.SpawnId || creature->GetEntry() != target.Entry ||
        data->mapId != target.World.MapId || !MatchesPosition(data->spawnPoint, target.SpawnPoint))
        return Error("STALE_DELETE");
    if (std::string_view const rejection = GetSelectionDeleteRejection(player, *creature); !rejection.empty())
        return Error(rejection);

    Persistence::Delete(target.SpawnId, BeginMutation(player, session, MutationKind::Delete, target.Token));
    return FindReceipt(session, MutationKind::Delete, token)->Reply.value_or(Error("PENDING"));
}

void Expire(Player const& player, Session& session, Clock::time_point now)
{
    if (session.ActivePreview && (session.ActivePreview->Expires <= now || !CanPreview(player) ||
        !session.ActivePreview->World.Matches(player)))
        DestroyPreview(session, player.GetGUID());
    if (session.PendingDelete && (session.PendingDelete->Expires <= now || !HasWorldContext(player) ||
        player.GetTarget() != session.PendingDelete->Guid || !HasPermission(player, rbac::RBAC_PERM_COMMAND_NPC_DELETE) ||
        !session.PendingDelete->World.Matches(player)))
        session.PendingDelete.reset();
    std::erase_if(session.Receipts, [now](Receipt const& receipt) { return receipt.Reply && receipt.Expires <= now; });
    if (session.CancelReceiptExpires <= now)
        session.CanceledToken.clear();
}

void VerifyAdjustment(Player const& player, Session& session)
{
    if (!session.ActivePreview)
        return;

    Preview& preview = *session.ActivePreview;
    TempSummon* marker = FindPreview(preview, player.GetGUID());
    if (!marker)
    {
        session.ActivePreview.reset();
        return;
    }
    if (!preview.LastAdjustment || preview.LastAdjustment->Reply || UpdateTick <= preview.LastAdjustment->SubmittedOnTick + 1)
        return;

    Adjustment& adjustment = *preview.LastAdjustment;
    if (!MatchesPosition(*marker, adjustment.Destination.Point))
    {
        if (MatchesPosition(*marker, preview.Current.Point))
            adjustment.Reply = Error("NO_SAFE_POSITION");
        else
            DestroyPreview(session, player.GetGUID());
        return;
    }

    AcknowledgeAdjustment(*marker, preview, adjustment);
}
}

CatalogReply Handle(Player& player, std::string_view operation, std::string_view arguments)
{
    if (!CanUseEditor(player))
        return Error("FORBIDDEN");
    if (operation == "NPC_STATS")
    {
        if (!player.IsInWorld() || player.IsBeingTeleported())
            return Error("INVALID_CONTEXT");
        return ReadStats(player, arguments);
    }
    Session& session = Sessions[player.GetGUID()];
    Expire(player, session, Clock::now());

    if (operation == "PREVIEW_CANCEL")
    {
        if (MutationPending(session))
            return Error("BUSY");
        return Cancel(player, session, arguments);
    }
    if (operation == "DELETE_STAGE" || operation == "DELETE_CONFIRM")
    {
        if (!HasPermission(player, rbac::RBAC_PERM_COMMAND_NPC_DELETE))
            return Error("FORBIDDEN");
        if (operation == "DELETE_STAGE" && !HasWorldContext(player))
            return Error("INVALID_CONTEXT");
        return operation == "DELETE_STAGE" ? StageDelete(player, session, arguments) : ConfirmDelete(player, session, arguments);
    }
    if (!HasPermission(player, rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP))
        return Error("FORBIDDEN");
    if (operation == "NPC_STATS_RANGE" || operation == "NPC_COMBAT_RANGE")
        return ReadStatRanges(player, session, operation == "NPC_STATS_RANGE", arguments);
    if (operation == "SPAWN_SAVE")
        return Save(player, session, arguments);
    if (!CanPreview(player))
        return Error("INVALID_CONTEXT");
    if (MutationPending(session))
        return Error("BUSY");
    if (operation == "PREVIEW_START")
        return Start(player, session, arguments);
    if (operation == "PREVIEW_NAME")
        return RenamePreview(player, session, arguments);
    if (operation == "PREVIEW_ADJUST")
        return Adjust(player, session, arguments);
    if (operation == "PREVIEW_SET")
        return Set(player, session, arguments);
    return Error("UNKNOWN_OPERATION");
}

void Cleanup(Player& player)
{
    auto const found = Sessions.find(player.GetGUID());
    if (found == Sessions.end())
        return;
    DestroyPreview(found->second, player.GetGUID());
    found->second.PendingDelete.reset();
    // Keep submitted mutations and their receipts until disconnect or receipt expiry.
}

void Update()
{
    ++UpdateTick;
    auto const now = Clock::now();
    bool const enabled = sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true);
    for (auto it = Sessions.begin(); it != Sessions.end();)
    {
        Session& session = it->second;
        Player* player = enabled ? ObjectAccessor::FindConnectedPlayer(it->first) : nullptr;
        if (!player || !CanUseEditor(*player))
        {
            DestroyPreview(session, it->first);
            it = Sessions.erase(it);
            continue;
        }

        Expire(*player, session, now);
        VerifyAdjustment(*player, session);
        if (!session.ActivePreview && !session.PendingDelete && session.Receipts.empty() && session.CanceledToken.empty())
            it = Sessions.erase(it);
        else
            ++it;
    }
}
}
