-- Run only while worldserver is stopped, after removing all item 399590 instances.
-- Use the realm's HotfixDatabaseInfo database.
START TRANSACTION;
SET @oakwood_item = 399590;
-- The legacy remover also works before Item Maker has been installed.
SET @oakwood_managed = 1;
SET @oakwood_guard_sql = IF(
    EXISTS (SELECT 1 FROM `information_schema`.`TABLES` WHERE `TABLE_SCHEMA` = DATABASE() AND `TABLE_NAME` = 'woweditor_item'),
    'SET @oakwood_managed = EXISTS (SELECT 1 FROM `woweditor_item` WHERE `itemId` = @oakwood_item)',
    'SET @oakwood_managed = 0');
PREPARE oakwood_guard FROM @oakwood_guard_sql;
EXECUTE oakwood_guard;
DEALLOCATE PREPARE oakwood_guard;

SET @oakwood_owned = NOT @oakwood_managed AND (
    EXISTS (SELECT 1 FROM `item` WHERE `ID` = @oakwood_item AND `VerifiedBuild` = 71037
        AND `ClassID` = 4 AND `SubclassID` = 2 AND `InventoryType` = 10 AND `IconFileDataID` = 132939)
    AND EXISTS (SELECT 1 FROM `item_sparse` WHERE `ID` = @oakwood_item AND `VerifiedBuild` = 71037
        AND BINARY `Display` = 'Oakwood Gloves' AND BINARY `Description` = 'Made for those who work the land.'
        AND `InventoryType` = 10 AND `OverallQualityID` = 2 AND `ItemLevel` = 13 AND `RequiredLevel` = 10
        AND `Bonding` = 2 AND `StatModifierBonusStat1` = 4 AND `StatPercentEditor1` = 10000
        AND `StatModifierBonusStat2` = 7 AND `StatPercentEditor2` = 15000 AND `QualityModifier` = 0 AND `Flags2` = 4194304)
    AND EXISTS (SELECT 1 FROM `item_modified_appearance` WHERE `ID` = @oakwood_item AND `VerifiedBuild` = 71037
        AND `ItemID` = @oakwood_item AND `ItemAppearanceID` = 63871 AND `ItemAppearanceModifierID` = 0
        AND `TransmogSourceTypeEnum` = 8)
    AND (SELECT COUNT(*) FROM `hotfix_data` WHERE `RecordId` = @oakwood_item AND `Status` = 1 AND `VerifiedBuild` = 71037
        AND (`Id`, `UniqueId`, `TableHash`) IN (
            (27000600, 1900000600, 1344507586),
            (27000601, 1900000601, 2442913102),
            (27000602, 1900000602, 3834752085)
        )) = 3
    AND (SELECT COUNT(*) FROM `item` WHERE `ID` = @oakwood_item) = 1
    AND (SELECT COUNT(*) FROM `item_sparse` WHERE `ID` = @oakwood_item) = 1
    AND (SELECT COUNT(*) FROM `item_modified_appearance` WHERE `ID` = @oakwood_item OR `ItemID` = @oakwood_item) = 1
    AND (SELECT COUNT(*) FROM `hotfix_data` WHERE `RecordId` = @oakwood_item
        AND `TableHash` IN (1344507586, 2442913102, 3834752085)) = 3
);

DELETE FROM `hotfix_data` WHERE @oakwood_owned AND `RecordId` = @oakwood_item AND `Status` = 1 AND `VerifiedBuild` = 71037
    AND (`Id`, `UniqueId`, `TableHash`) IN (
        (27000600, 1900000600, 1344507586),
        (27000601, 1900000601, 2442913102),
        (27000602, 1900000602, 3834752085)
    );
DELETE FROM `item_modified_appearance` WHERE @oakwood_owned AND `ID` = @oakwood_item AND `VerifiedBuild` = 71037;
DELETE FROM `item_sparse` WHERE @oakwood_owned AND `ID` = @oakwood_item AND `VerifiedBuild` = 71037;
DELETE FROM `item` WHERE @oakwood_owned AND `ID` = @oakwood_item AND `VerifiedBuild` = 71037;
COMMIT;

SELECT CASE
    WHEN @oakwood_managed THEN 'Blocked: Item Maker manages Oakwood Gloves. Nothing changed.'
    WHEN @oakwood_owned THEN 'Removed Oakwood Gloves hotfixes (399590).'
    ELSE 'Blocked: Oakwood hotfix ownership could not be confirmed. Nothing changed.'
END AS `OakwoodGloves`;
