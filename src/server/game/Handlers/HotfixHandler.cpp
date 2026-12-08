/*
 * This file is part of the TrinityCore Project. See AUTHORS file for Copyright information
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by the
 * Free Software Foundation; either version 2 of the License, or (at your
 * option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
 * more details.
 *
 * You should have received a copy of the GNU General Public License along
 * with this program. If not, see <http://www.gnu.org/licenses/>.
 */

#include "WorldSession.h"
#include "GameTime.h"
#include "HotfixPackets.h"
#include "Log.h"
#include "MapUtils.h"
#include "World.h"
#include "WorldSocket.h"
#include <chrono>

namespace
{
// TactKey.db2
constexpr uint32 TactKeyTableHash = 0xDF2F53CF;
using Clock = std::chrono::steady_clock;
constexpr auto RuntimeHotfixOfferInterval = std::chrono::milliseconds(1250);
constexpr auto RuntimeHotfixDeliveryGrace = std::chrono::milliseconds(125);
constexpr std::size_t MaxRuntimeHotfixesInOffer = 64;
}

void WorldSession::HandleDBQueryBulk(WorldPackets::Hotfix::DBQueryBulk& dbQuery)
{
    DB2StorageBase const* store = sDB2Manager.GetStorage(dbQuery.TableHash);
    for (WorldPackets::Hotfix::DBQueryBulk::DBQueryRecord const& record : dbQuery.Queries)
    {
        WorldPackets::Hotfix::DBReply dbReply;
        dbReply.TableHash = dbQuery.TableHash;
        dbReply.RecordID = record.RecordID;

        if (store && store->HasRecord(record.RecordID))
        {
            dbReply.Status = DB2Manager::HotfixRecord::Status::Valid;
            dbReply.Timestamp = GameTime::GetGameTime();
            store->WriteRecord(record.RecordID, GetSessionDbcLocale(), dbReply.Data);

            if (std::vector<DB2Manager::HotfixOptionalData> const* optionalDataEntries = sDB2Manager.GetHotfixOptionalData(dbQuery.TableHash, record.RecordID, GetSessionDbcLocale()))
            {
                for (DB2Manager::HotfixOptionalData const& optionalData : *optionalDataEntries)
                {
                    dbReply.Data << uint32(optionalData.Key);
                    dbReply.Data.append(optionalData.Data.data(), optionalData.Data.size());
                }
            }
        }
        else
        {
            TC_LOG_TRACE("network", "CMSG_DB_QUERY_BULK: {} requested non-existing entry {} in datastore: {}", GetPlayerInfo(), record.RecordID, dbQuery.TableHash);
            dbReply.Timestamp = GameTime::GetGameTime();

            // A TACT key we don't hold: answer "not public", as live does for every key Blizzard hasn't released. A client
            // with an empty hotfix cache asks for dozens of them while entering the world, and the 1.60.1.70938 client
            // crashes (null read) after a batch of Invalid answers for TactKey.
            if (dbQuery.TableHash == TactKeyTableHash)
                dbReply.Status = DB2Manager::HotfixRecord::Status::NotPublic;
        }

        SendPacket(dbReply.Write());
    }
}

void WorldSession::SendAvailableHotfixes()
{
    WorldPackets::Hotfix::AvailableHotfixes availableHotfixes;
    availableHotfixes.VirtualRealmAddress = GetVirtualRealmAddress();
    for (auto const& [pushId, push] : sDB2Manager.GetHotfixData())
    {
        if (!(push.AvailableLocalesMask & (1 << GetSessionDbcLocale())))
            continue;

        DB2Manager::HotfixRecord const& first = push.Records.front();
        if (sDB2Manager.GetCreatureNameHotfixPreviewAccount(first))
            continue;
        availableHotfixes.Hotfixes.insert(first.ID);
        if (sDB2Manager.IsCreatureSpawnNameHotfix(first))
            _pendingCreatureSpawnNameHotfixes.erase(first.RecordID);
    }

    SendPacket(availableHotfixes.Write());
    _hasSentAvailableHotfixes = true;
    _nextRuntimeHotfixOffer = Clock::now() + RuntimeHotfixOfferInterval;
    // The complete manifest already offered every runtime item registered for this locale.
    _runtimeItemManifestGeneration = sDB2Manager._runtimeItemHotfixGeneration;
    _pendingRuntimeItemHotfixOffers.clear();
}

bool WorldSession::HasDeliveredCreatureSpawnNameHotfix(int32 recordId) const
{
    auto const delivered = _deliveredCreatureNameHotfixes.find(recordId);
    return delivered != _deliveredCreatureNameHotfixes.end() && Clock::now() >= delivered->second;
}

bool WorldSession::HasDeliveredRuntimeItemHotfixes() const
{
    return HasDeliveredRuntimeItemHotfixes(DB2Manager::OakwoodRuntimeItemId);
}

bool WorldSession::HasDeliveredRuntimeItemHotfixes(uint32 itemId) const
{
    auto const delivery = _runtimeItemHotfixDeliveries.find(itemId);
    return delivery != _runtimeItemHotfixDeliveries.end() && delivery->second.Mask == DB2Manager::RuntimeItemHotfixMask
        && Clock::now() >= delivery->second.Ready;
}

bool WorldSession::FlushRuntimeHotfixOffers()
{
    if (!_pendingCreaturePreviewNameHotfix && _pendingCreatureSpawnNameHotfixes.empty() && _pendingRuntimeItemHotfixOffers.empty())
        return false;
    if (!m_Socket[CONNECTION_TYPE_REALM] || !m_Socket[CONNECTION_TYPE_REALM]->IsOpen())
    {
        _pendingCreaturePreviewNameHotfix.reset();
        _pendingCreatureSpawnNameHotfixes.clear();
        _pendingRuntimeItemHotfixOffers.clear();
        return false;
    }

    Clock::time_point const now = Clock::now();
    // Share the native request bucket with login and ordinary hotfix traffic.
    if (now < _nextRuntimeHotfixOffer || GameTime::GetGameTime() <= _lastHotfixRequest)
        return true;

    WorldPackets::Hotfix::AvailableHotfixes offer;
    offer.VirtualRealmAddress = GetVirtualRealmAddress();
    if (_pendingCreaturePreviewNameHotfix)
    {
        int32 const id = *_pendingCreaturePreviewNameHotfix;
        _pendingCreaturePreviewNameHotfix.reset();
        DB2Manager::HotfixRecord const* record = sDB2Manager.GetCreatureSpawnNameHotfix(id);
        if (record && !_deliveredCreatureNameHotfixes.contains(id)
            && sDB2Manager.GetCreatureNameHotfixPreviewAccount(*record) == GetAccountId())
        {
            offer.Hotfixes.insert(record->ID);
            _offeredCreaturePreviewNameHotfixes.insert(id);
        }
    }

    // Leave room for all missing rows of an item in the same native request.
    while (!_pendingRuntimeItemHotfixOffers.empty()
        && offer.Hotfixes.size() <= MaxRuntimeHotfixesInOffer - DB2Manager::RuntimeItemHotfixCount)
    {
        uint32 const itemId = *_pendingRuntimeItemHotfixOffers.begin();
        _pendingRuntimeItemHotfixOffers.erase(_pendingRuntimeItemHotfixOffers.begin());
        auto const& records = sDB2Manager._runtimeItemHotfixes.at(itemId).Records;
        RuntimeItemHotfixDelivery& delivery = _runtimeItemHotfixDeliveries[itemId];
        for (std::size_t i = 0; i < records.size(); ++i)
            if (!(delivery.Mask & (1u << i)))
                offer.Hotfixes.insert(records[i].ID);
        delivery.Offered = true;
    }

    while (!_pendingCreatureSpawnNameHotfixes.empty() && offer.Hotfixes.size() < MaxRuntimeHotfixesInOffer)
    {
        int32 const id = *_pendingCreatureSpawnNameHotfixes.begin();
        _pendingCreatureSpawnNameHotfixes.erase(_pendingCreatureSpawnNameHotfixes.begin());
        DB2Manager::HotfixRecord const* record = sDB2Manager.GetCreatureSpawnNameHotfix(id);
        if (record && !_deliveredCreatureNameHotfixes.contains(id) && !sDB2Manager.GetCreatureNameHotfixPreviewAccount(*record))
            offer.Hotfixes.insert(record->ID);
    }

    if (!offer.Hotfixes.empty())
    {
        SendPacket(offer.Write());
        _nextRuntimeHotfixOffer = now + RuntimeHotfixOfferInterval;
        TC_LOG_TRACE("network.hotfix", "Offered {} runtime hotfixes to {}.", offer.Hotfixes.size(), GetPlayerInfo());
    }
    return !_pendingCreatureSpawnNameHotfixes.empty() || !_pendingRuntimeItemHotfixOffers.empty();
}

void WorldSession::HandleHotfixRequest(WorldPackets::Hotfix::HotfixRequest& hotfixQuery)
{
    _lastHotfixRequest = GameTime::GetGameTime();
    DB2Manager::HotfixContainer const& hotfixes = sDB2Manager.GetHotfixData();
    WorldPackets::Hotfix::HotfixConnect hotfixQueryResponse;
    hotfixQueryResponse.Hotfixes.reserve(hotfixQuery.Hotfixes.size());
    for (int32 hotfixId : hotfixQuery.Hotfixes)
    {
        if (DB2Manager::HotfixPush const* hotfixRecords = Trinity::Containers::MapGetValuePtr(hotfixes, hotfixId))
        {
            for (DB2Manager::HotfixRecord const& hotfixRecord : hotfixRecords->Records)
            {
                if (!(hotfixRecord.AvailableLocalesMask & (1 << GetSessionDbcLocale())))
                    continue;
                uint32 const previewAccount = sDB2Manager.GetCreatureNameHotfixPreviewAccount(hotfixRecord);
                if (previewAccount && (previewAccount != GetAccountId() || !_offeredCreaturePreviewNameHotfixes.contains(hotfixRecord.RecordID)))
                    continue;

                WorldPackets::Hotfix::HotfixConnect::HotfixData& hotfixData = hotfixQueryResponse.Hotfixes.emplace_back();
                hotfixData.Record = hotfixRecord;
                if (hotfixRecord.HotfixStatus == DB2Manager::HotfixRecord::Status::Valid)
                {
                    DB2StorageBase const* storage = sDB2Manager.GetStorage(hotfixRecord.TableHash);
                    if (storage && storage->HasRecord(uint32(hotfixRecord.RecordID)))
                    {
                        std::size_t pos = hotfixQueryResponse.HotfixContent.size();
                        storage->WriteRecord(uint32(hotfixRecord.RecordID), GetSessionDbcLocale(), hotfixQueryResponse.HotfixContent);

                        if (std::vector<DB2Manager::HotfixOptionalData> const* optionalDataEntries = sDB2Manager.GetHotfixOptionalData(hotfixRecord.TableHash, hotfixRecord.RecordID, GetSessionDbcLocale()))
                        {
                            for (DB2Manager::HotfixOptionalData const& optionalData : *optionalDataEntries)
                            {
                                hotfixQueryResponse.HotfixContent << uint32(optionalData.Key);
                                hotfixQueryResponse.HotfixContent.append(optionalData.Data.data(), optionalData.Data.size());
                            }
                        }

                        hotfixData.Size = hotfixQueryResponse.HotfixContent.size() - pos;
                    }
                    else if (std::vector<uint8> const* blobData = sDB2Manager.GetHotfixBlobData(hotfixRecord.TableHash, hotfixRecord.RecordID, GetSessionDbcLocale()))
                    {
                        hotfixData.Size = blobData->size();
                        hotfixQueryResponse.HotfixContent.append(blobData->data(), blobData->size());
                        TC_LOG_TRACE("network.hotfix", "Queued hotfix blob push {}, record {}, table 0x{:X}, {} bytes, for {}.",
                            hotfixRecord.ID.PushID, hotfixRecord.RecordID, hotfixRecord.TableHash, hotfixData.Size, GetPlayerInfo());
                    }
                    else
                        // Do not send Status::Valid when we don't have a hotfix blob for current locale
                        hotfixData.Record.HotfixStatus = storage ? DB2Manager::HotfixRecord::Status::RecordRemoved : DB2Manager::HotfixRecord::Status::Invalid;
                }
            }
        }
    }

    bool const realmConnected = m_Socket[CONNECTION_TYPE_REALM] && m_Socket[CONNECTION_TYPE_REALM]->IsOpen();
    SendPacket(hotfixQueryResponse.Write());
    if (!realmConnected)
        return;

    Clock::time_point const ready = Clock::now() + RuntimeHotfixDeliveryGrace;
    for (WorldPackets::Hotfix::HotfixConnect::HotfixData const& hotfix : hotfixQueryResponse.Hotfixes)
    {
        if (!hotfix.Size || hotfix.Record.HotfixStatus != DB2Manager::HotfixRecord::Status::Valid)
            continue;
        if (sDB2Manager.IsCreatureSpawnNameHotfix(hotfix.Record))
        {
            _deliveredCreatureNameHotfixes.try_emplace(hotfix.Record.RecordID, ready);
            _pendingCreatureSpawnNameHotfixes.erase(hotfix.Record.RecordID);
        }
        if (auto const* part = sDB2Manager.FindRuntimeItemHotfix(hotfix.Record))
        {
            RuntimeItemHotfixDelivery& delivery = _runtimeItemHotfixDeliveries[part->ItemId];
            uint8 const bit = 1u << part->Index;
            if (!(delivery.Mask & bit))
            {
                delivery.Mask |= bit;
                if (delivery.Mask == DB2Manager::RuntimeItemHotfixMask)
                {
                    _pendingRuntimeItemHotfixOffers.erase(part->ItemId);
                    delivery.Ready = ready;
                }
            }
            TC_LOG_TRACE("network.hotfix", "Queued runtime item hotfix push {}, record {}, table 0x{:X}, {} bytes, for {}.",
                hotfix.Record.ID.PushID, hotfix.Record.RecordID, hotfix.Record.TableHash, hotfix.Size, GetPlayerInfo());
        }
    }
}
