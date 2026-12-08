-- Run manually in the realm's HotfixDatabaseInfo database while worldserver is stopped.
-- Selectors are gated together so a known collision leaves all item tables untouched.
START TRANSACTION;
SET @briarwood_item = 399589;
SET @briarwood_free = NOT (
    EXISTS (SELECT 1 FROM `item` WHERE `ID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_sparse` WHERE `ID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_sparse_locale` WHERE `ID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_search_name` WHERE `ID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_modified_appearance` WHERE `ID` = @briarwood_item OR `ItemID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_modified_appearance_extra` WHERE `ID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_x_item_effect` WHERE `ItemID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_x_bonus_tree` WHERE `ItemID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_spec_override` WHERE `ItemID` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` IN (27000589, 27000590, 27000591)
        OR `UniqueId` IN (1900000589, 1900000590, 1900000591)
        OR (`RecordId` = @briarwood_item AND `TableHash` IN (1344507586, 2442913102, 3834752085, 428746933)))
    OR EXISTS (SELECT 1 FROM `hotfix_blob` WHERE `RecordId` = @briarwood_item
        AND `TableHash` IN (1344507586, 2442913102, 3834752085, 428746933))
    OR EXISTS (SELECT 1 FROM `hotfix_optional_data` WHERE `RecordId` = @briarwood_item
        AND `TableHash` IN (1344507586, 2442913102, 3834752085, 428746933))
);

-- The icon and native equipment sounds are from Forest Leather Gloves (3058).
INSERT INTO `item`
    (`ID`, `ClassID`, `SubclassID`, `Material`, `InventoryType`, `SoundOverrideSubclassID`, `IconFileDataID`, `ItemGroupSoundsID`, `VerifiedBuild`)
SELECT @briarwood_item, 4, 2, 8, 10, -1, 132955, 7, 71037
WHERE @briarwood_free;

-- Level 13 uncommon Hands have two stat points and 41 native base armor in build 71037.
-- Allocations 15000/10000 give +3 Agility/+2 Stamina. QualityModifier provides +1 bonus armor.
INSERT INTO `item_sparse`
    (`ID`, `Description`, `Display3`, `Display2`, `Display1`, `Display`, `QualityModifier`,
     `StatPercentEditor1`, `StatPercentEditor2`, `StatModifierBonusStat1`, `StatModifierBonusStat2`,
     `StatModifierBonusStat3`, `StatModifierBonusStat4`, `StatModifierBonusStat5`, `StatModifierBonusStat6`,
     `StatModifierBonusStat7`, `StatModifierBonusStat8`, `StatModifierBonusStat9`, `StatModifierBonusStat10`,
     `Stackable`, `AllowableRace1`, `AllowableRace2`, `VendorStackCount`, `PriceVariance`, `PriceRandomValue`,
     `ItemLevel`, `AllowableClass`, `Material`, `Bonding`, `RequiredLevel`, `InventoryType`, `OverallQualityID`, `VerifiedBuild`)
SELECT @briarwood_item, 'Stitched by the craftsmen of Elwynn.', '', '', '', 'Briarwood Gloves', 1,
    15000, 10000, 3, 7, -1, -1, -1, -1, -1, -1, -1, -1,
    1, -1, -1, 1, 1.0, 1.0, 13, -1, 8, 2, 10, 10, 2, 71037
WHERE @briarwood_free;

-- Forest Leather Gloves' stock ItemAppearance (64154) already points to ItemDisplayInfo 10303.
INSERT INTO `item_modified_appearance`
    (`ID`, `ItemID`, `ItemAppearanceModifierID`, `ItemAppearanceID`, `OrderIndex`, `TransmogSourceTypeEnum`, `Flags`, `VerifiedBuild`)
SELECT @briarwood_item, @briarwood_item, 0, 64154, 0, 4, 0, 71037
WHERE @briarwood_free;

INSERT INTO `hotfix_data` (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`)
SELECT 27000589, 1900000589, 1344507586, @briarwood_item, 1, 71037 WHERE @briarwood_free
UNION ALL SELECT 27000590, 1900000590, 2442913102, @briarwood_item, 1, 71037 WHERE @briarwood_free
UNION ALL SELECT 27000591, 1900000591, 3834752085, @briarwood_item, 1, 71037 WHERE @briarwood_free;
COMMIT;

SELECT IF(@briarwood_free, 'Installed Briarwood Gloves hotfixes (399589).',
    'Blocked: a Briarwood item, related record, or hotfix identifier already exists. Nothing changed.') AS `BriarwoodGloves`;
