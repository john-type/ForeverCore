-- Use only for a successful installation after every item 399589 instance is gone.
START TRANSACTION;
SET @briarwood_item = 399589;
SET @briarwood_owned = (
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

SELECT IF(@briarwood_owned, 'Removed Briarwood Gloves hotfixes (399589).',
    'Blocked: Briarwood hotfix ownership could not be confirmed. Nothing changed.') AS `BriarwoodGloves`;
