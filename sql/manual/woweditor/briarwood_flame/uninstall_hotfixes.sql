-- Unlearn the test spell from each character and log out before stopping worldserver.
-- Import only into the same HotfixDatabaseInfo database used for installation.
DELIMITER $$
CREATE PROCEDURE `woweditor_uninstall_briarwood_flame_1100500`()
remove_spell: BEGIN
    DECLARE spell_id INT DEFAULT 1100500;
    DECLARE row_id INT DEFAULT 101589;
    DECLARE client_build INT DEFAULT 71037;
    DECLARE error_message TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 error_message = MESSAGE_TEXT;
        ROLLBACK;
        SELECT CONCAT('Failed and rolled back: ', error_message) AS `BriarwoodFlame`;
    END;

    START TRANSACTION;
    -- Match the full registration and ownership of each DB2 row. A partial or
    -- replaced registration needs manual inspection before anything is deleted.
    IF (SELECT COUNT(*) FROM `hotfix_data` WHERE `Id` BETWEEN 99071037 AND 99071045) <> 9
        OR (SELECT COUNT(*) FROM `hotfix_data` WHERE `Id` BETWEEN 99071037 AND 99071045
            AND `UniqueId` = 1901100500 + (`Id` - 99071037)
            AND `RecordId` = CASE WHEN `Id` IN (99071037, 99071045) THEN spell_id ELSE row_id END
            AND `Status` = 1 AND `VerifiedBuild` = client_build
            AND `TableHash` = CASE `Id`
                WHEN 99071037 THEN 1187407512 WHEN 99071038 THEN 3322146344 WHEN 99071039 THEN 4030871717
                WHEN 99071040 THEN 2712461791 WHEN 99071041 THEN 3689412649 WHEN 99071042 THEN 4193483863
                WHEN 99071043 THEN 1720692227 WHEN 99071044 THEN 666345498 WHEN 99071045 THEN 3776013982
            END) <> 9
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` NOT BETWEEN 99071037 AND 99071045 AND (
            (`RecordId` = spell_id AND `TableHash` IN (1187407512, 3776013982))
            OR (`RecordId` = row_id AND `TableHash` IN (3322146344, 4030871717, 2712461791, 3689412649, 4193483863, 1720692227, 666345498))))
        OR NOT EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` = spell_id AND `VerifiedBuild` = client_build AND BINARY `Name` = 'Briarwood Flame')
        OR NOT EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `spell_power` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `spell_categories` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `spell_cooldowns` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `spell_interrupts` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `spell_x_spell_visual` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build)
        OR NOT EXISTS (SELECT 1 FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = spell_id
            AND `locale` = 'enUS' AND `VerifiedBuild` = client_build
            AND `Blob` = CONCAT(X'00', _utf8mb4'Hurls a bolt of flame at the enemy, causing 75 to 100 Fire damage.', X'0000'))
    THEN
        ROLLBACK;
        SELECT 'Blocked: the full Briarwood Flame ownership records do not match. Nothing changed.' AS `BriarwoodFlame`;
        LEAVE remove_spell;
    END IF;

    DELETE FROM `hotfix_data` WHERE `Id` BETWEEN 99071037 AND 99071045 AND `VerifiedBuild` = client_build;
    DELETE FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = spell_id AND `locale` = 'enUS' AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_x_spell_visual` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_interrupts` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_cooldowns` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_categories` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_power` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_effect` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_misc` WHERE `ID` = row_id AND `SpellID` = spell_id AND `VerifiedBuild` = client_build;
    DELETE FROM `spell_name` WHERE `ID` = spell_id AND `VerifiedBuild` = client_build;

    COMMIT;
    SELECT 'Removed Briarwood Flame (1100500) hotfixes.' AS `BriarwoodFlame`;
END$$
DELIMITER ;

CALL `woweditor_uninstall_briarwood_flame_1100500`();
DROP PROCEDURE `woweditor_uninstall_briarwood_flame_1100500`;
