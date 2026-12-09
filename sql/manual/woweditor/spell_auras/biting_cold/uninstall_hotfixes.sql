-- Remove all active copies of the aura and unlearn the spell from test characters
-- before stopping worldserver. Import into the same HotfixDatabaseInfo as install.
DELIMITER $$
CREATE PROCEDURE `woweditor_uninstall_biting_cold`()
change_spell: BEGIN
    DECLARE error_message TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 error_message = MESSAGE_TEXT;
        ROLLBACK;
        SELECT CONCAT('Failed and rolled back: ', error_message) AS `WoWEditorSpell`;
    END;

    START TRANSACTION;
    -- Require the exact registration and the owned typed and text rows.
    IF (SELECT COUNT(*) FROM `hotfix_data` WHERE `Id` BETWEEN 99071050 AND 99071053) <> 4
        OR (SELECT COUNT(*) FROM `hotfix_data` WHERE (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) IN
        ((99071050, 1901100510, 1187407512, 1100501, 1, 71037),
        (99071051, 1901100511, 3322146344, 101590, 1, 71037),
        (99071052, 1901100512, 4030871717, 101590, 1, 71037),
        (99071053, 1901100513, 3776013982, 1100501, 1, 71037))) <> 4
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` NOT BETWEEN 99071050 AND 99071053 AND (`TableHash`, `RecordId`) IN
            ((1187407512, 1100501), (3322146344, 101590), (4030871717, 101590), (3776013982, 1100501)))
        OR NOT EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` = 1100501 AND `Name` = _utf8mb4'Biting Cold' AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` = 101590 AND `Attributes1` = 67108864 AND `Attributes2` = 1024 AND `CastingTimeIndex` = 1
            AND `DurationIndex` = 3 AND `RangeIndex` = 1 AND `SchoolMask` = 16 AND `SpellIconFileDataID` = 135846 AND `SpellID` = 1100501 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = 101590 AND `EffectIndex` = 0 AND `Effect` = 6 AND `EffectAura` = 3
            AND `EffectAuraPeriod` = 5000 AND `EffectChainAmplitude` = 1 AND `EffectTriggerSpell` = 0 AND `PvpMultiplier` = 1 AND `GroupSizeBasePointsCoefficient` = 1 AND `EffectBasePoints` = 30 AND `EffectMiscValue1` = 0 AND `ImplicitTarget1` = 1 AND `SpellID` = 1100501 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 1100501 AND `locale` = 'enUS' AND `Blob` = CONCAT(X'00', _utf8mb4'Suffers 30 Frost damage every 5 seconds due to extreme cold.', X'00', _utf8mb4'Suffers 30 Frost damage every 5 seconds due to extreme cold.', X'00') AND `VerifiedBuild` = 71037)
    THEN
        ROLLBACK;
        SELECT 'Blocked: the full Biting Cold ownership records do not match. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

    DELETE FROM `hotfix_data` WHERE `Id` BETWEEN 99071050 AND 99071053 AND `VerifiedBuild` = 71037;
    DELETE FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 1100501 AND `locale` = 'enUS' AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_effect` WHERE `ID` = 101590 AND `SpellID` = 1100501 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_misc` WHERE `ID` = 101590 AND `SpellID` = 1100501 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_name` WHERE `ID` = 1100501 AND `VerifiedBuild` = 71037;

    COMMIT;
    SELECT 'Removed Biting Cold (1100501).' AS `WoWEditorSpell`;
END$$
DELIMITER ;

CALL `woweditor_uninstall_biting_cold`();
DROP PROCEDURE `woweditor_uninstall_biting_cold`;
