-- Remove all active copies of the aura and unlearn the spell from test characters
-- before stopping worldserver. Import into the same HotfixDatabaseInfo as install.
DELIMITER $$
CREATE PROCEDURE `woweditor_uninstall_shirtless_fury`()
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
    IF (SELECT COUNT(*) FROM `hotfix_data` WHERE `Id` BETWEEN 99071060 AND 99071065) <> 6
        OR (SELECT COUNT(*) FROM `hotfix_data` WHERE (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) IN
        ((99071060, 1901100520, 1187407512, 1100502, 1, 71037),
        (99071061, 1901100521, 3322146344, 101591, 1, 71037),
        (99071062, 1901100522, 4030871717, 101591, 1, 71037),
        (99071063, 1901100523, 4030871717, 101593, 1, 71037),
        (99071064, 1901100524, 666345498, 101591, 1, 71037),
        (99071065, 1901100525, 3776013982, 1100502, 1, 71037))) <> 6
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` NOT BETWEEN 99071060 AND 99071065 AND (`TableHash`, `RecordId`) IN
            ((1187407512, 1100502), (3322146344, 101591), (4030871717, 101591), (4030871717, 101593),
             (666345498, 101591), (3776013982, 1100502)))
        OR NOT EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` = 1100502 AND `Name` = _utf8mb4'Shirtless Fury' AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` = 101591 AND `CastingTimeIndex` = 1 AND `DurationIndex` = 3 AND `RangeIndex` = 1
            AND `SchoolMask` = 1 AND `SpellIconFileDataID` = 136224 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = 101591 AND `EffectIndex` = 0 AND `Effect` = 6 AND `EffectAura` = 79
            AND `EffectAuraPeriod` = 0 AND `EffectChainAmplitude` = 1 AND `EffectTriggerSpell` = 0 AND `PvpMultiplier` = 1 AND `GroupSizeBasePointsCoefficient` = 1 AND `EffectBasePoints` = 50 AND `EffectMiscValue1` = 1 AND `ImplicitTarget1` = 1 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = 101593 AND `EffectIndex` = 1 AND `Effect` = 6 AND `EffectAura` = 31
            AND `EffectAuraPeriod` = 0 AND `EffectChainAmplitude` = 1 AND `EffectTriggerSpell` = 0 AND `PvpMultiplier` = 1 AND `GroupSizeBasePointsCoefficient` = 1 AND `EffectBasePoints` = 30 AND `EffectMiscValue1` = 0 AND `ImplicitTarget1` = 1 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_x_spell_visual` WHERE `ID` = 101591 AND `SpellVisualID` = 870 AND `Probability` = 1 AND `Priority` = 1
            AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 1100502 AND `locale` = 'enUS' AND `Blob` = CONCAT(X'00', _utf8mb4'Physical damage dealt increased by 50% and movement speed increased by 30%.', X'00', _utf8mb4'Physical damage dealt increased by 50% and movement speed increased by 30%.', X'00') AND `VerifiedBuild` = 71037)
    THEN
        ROLLBACK;
        SELECT 'Blocked: the full Shirtless Fury ownership records do not match. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

    DELETE FROM `hotfix_data` WHERE `Id` BETWEEN 99071060 AND 99071065 AND `VerifiedBuild` = 71037;
    DELETE FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 1100502 AND `locale` = 'enUS' AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_x_spell_visual` WHERE `ID` = 101591 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_effect` WHERE `ID` = 101593 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_effect` WHERE `ID` = 101591 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_misc` WHERE `ID` = 101591 AND `SpellID` = 1100502 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_name` WHERE `ID` = 1100502 AND `VerifiedBuild` = 71037;

    COMMIT;
    SELECT 'Removed Shirtless Fury (1100502).' AS `WoWEditorSpell`;
END$$
DELIMITER ;

CALL `woweditor_uninstall_shirtless_fury`();
DROP PROCEDURE `woweditor_uninstall_shirtless_fury`;
