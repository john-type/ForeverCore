-- Use only for a successful installation after every item 399589 instance is gone.
START TRANSACTION;
SET @briarwood_item = 399589;
SET @briarwood_hotfix_removed = 0;
-- The legacy remover also works before Item Maker has been installed.
SET @briarwood_managed = 1;
SET @briarwood_guard_sql = IF(
    EXISTS (SELECT 1 FROM `information_schema`.`TABLES` WHERE `TABLE_SCHEMA` = DATABASE() AND `TABLE_NAME` = 'woweditor_item'),
    'SET @briarwood_managed = EXISTS (SELECT 1 FROM `woweditor_item` WHERE `itemId` = @briarwood_item)',
    'SET @briarwood_managed = 0');
PREPARE briarwood_guard FROM @briarwood_guard_sql;
EXECUTE briarwood_guard;
DEALLOCATE PREPARE briarwood_guard;

SET @briarwood_owned = NOT @briarwood_managed AND (
    EXISTS (SELECT 1 FROM `item` WHERE `ID` = @briarwood_item AND `VerifiedBuild` = 71037
        AND `ClassID` = 4 AND `SubclassID` = 2 AND `InventoryType` = 10 AND `IconFileDataID` = 132955)
    AND EXISTS (SELECT 1 FROM `item_sparse` WHERE `ID` = @briarwood_item AND `VerifiedBuild` = 71037
        AND BINARY `Display` = 'Briarwood Gloves' AND BINARY `Description` = 'Stitched by the craftsmen of Elwynn.')
    AND EXISTS (SELECT 1 FROM `item_modified_appearance` WHERE `ID` = @briarwood_item AND `VerifiedBuild` = 71037
        AND `ItemID` = @briarwood_item AND `ItemAppearanceID` = 64154 AND `ItemAppearanceModifierID` = 0)
    AND (SELECT COUNT(*) FROM `hotfix_data` WHERE `RecordId` = @briarwood_item AND `Status` = 1 AND `VerifiedBuild` = 71037
        AND (`Id`, `UniqueId`, `TableHash`) IN (
            (27000589, 1900000589, 1344507586),
            (27000590, 1900000590, 2442913102),
            (27000591, 1900000591, 3834752085)
        )) = 3
);

DELETE FROM `hotfix_data` WHERE @briarwood_owned AND `RecordId` = @briarwood_item AND `Status` = 1 AND `VerifiedBuild` = 71037
    AND (`Id`, `UniqueId`, `TableHash`) IN (
        (27000589, 1900000589, 1344507586),
        (27000590, 1900000590, 2442913102),
        (27000591, 1900000591, 3834752085)
    );
DELETE FROM `item_modified_appearance` WHERE @briarwood_owned AND `ID` = @briarwood_item AND `VerifiedBuild` = 71037;
DELETE FROM `item_sparse` WHERE @briarwood_owned AND `ID` = @briarwood_item AND `VerifiedBuild` = 71037;
DELETE FROM `item` WHERE @briarwood_owned AND `ID` = @briarwood_item AND `VerifiedBuild` = 71037;
COMMIT;
SET @briarwood_hotfix_removed = @briarwood_owned;

SELECT CASE
    WHEN @briarwood_managed THEN 'Blocked: Item Maker manages Briarwood Gloves. Nothing changed.'
    WHEN @briarwood_owned THEN 'Removed Briarwood Gloves hotfixes (399589).'
    ELSE 'Blocked: Briarwood hotfix ownership could not be confirmed. Nothing changed.'
END AS `BriarwoodGloves`;
