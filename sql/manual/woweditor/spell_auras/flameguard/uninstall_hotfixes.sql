-- Remove all active copies of the aura and unlearn the spell from test characters
-- before stopping worldserver. Import into the same HotfixDatabaseInfo as install.
DELIMITER $$
CREATE PROCEDURE `woweditor_uninstall_flameguard`()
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
    IF (SELECT COUNT(*) FROM `hotfix_data` WHERE `Id` BETWEEN 99071070 AND 99071079) <> 10
        OR (SELECT COUNT(*) FROM `hotfix_data` WHERE (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) IN
        ((99071070, 1901100530, 1187407512, 1100503, 1, 71037),
        (99071071, 1901100531, 3322146344, 101592, 1, 71037),
        (99071072, 1901100532, 4030871717, 101592, 1, 71037),
        (99071073, 1901100533, 4096770149, 101592, 1, 71037),
        (99071074, 1901100534, 3776013982, 1100503, 1, 71037),
        (99071075, 1901100535, 1187407512, 950504, 1, 71037),
        (99071076, 1901100536, 3322146344, 101594, 1, 71037),
        (99071077, 1901100537, 4030871717, 101594, 1, 71037),
        (99071078, 1901100538, 3689412649, 101594, 1, 71037),
        (99071079, 1901100539, 3776013982, 950504, 1, 71037))) <> 10
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` NOT BETWEEN 99071070 AND 99071079 AND (`TableHash`, `RecordId`) IN
            ((1187407512, 1100503), (3322146344, 101592), (4030871717, 101592), (4096770149, 101592),
             (3776013982, 1100503), (1187407512, 950504), (3322146344, 101594), (4030871717, 101594),
             (3689412649, 101594), (3776013982, 950504)))
        OR NOT EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` = 1100503 AND `Name` = _utf8mb4'Flameguard' AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` = 101592 AND `CastingTimeIndex` = 1 AND `DurationIndex` = 30 AND `RangeIndex` = 1
            AND `SchoolMask` = 4 AND `SpellIconFileDataID` = 135806 AND `SpellID` = 1100503 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = 101592 AND `EffectIndex` = 0 AND `Effect` = 6 AND `EffectAura` = 42
            AND `EffectAuraPeriod` = 0 AND `EffectChainAmplitude` = 1 AND `EffectTriggerSpell` = 950504 AND `PvpMultiplier` = 1 AND `GroupSizeBasePointsCoefficient` = 1 AND `EffectBasePoints` = 0 AND `EffectMiscValue1` = 0 AND `ImplicitTarget1` = 1 AND `SpellID` = 1100503 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_aura_options` WHERE `ID` = 101592 AND `ProcChance` = 100 AND `ProcTypeMask1` = 8 AND `SpellID` = 1100503 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 1100503 AND `locale` = 'enUS' AND `Blob` = CONCAT(X'00', _utf8mb4'Deals 12 Fire damage to melee attackers.', X'00', _utf8mb4'Deals 12 Fire damage to melee attackers.', X'00') AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` = 950504 AND `Name` = _utf8mb4'Flameguard' AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` = 101594 AND `Attributes2` = 128 AND `Attributes3` = 536870912 AND `Attributes4` = 262144
            AND `Attributes5` = 16384 AND `CastingTimeIndex` = 1 AND `DurationIndex` = 0 AND `RangeIndex` = 6 AND `SchoolMask` = 4 AND `SpellIconFileDataID` = 135806 AND `SpellID` = 950504 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = 101594 AND `EffectIndex` = 0 AND `Effect` = 2 AND `EffectAura` = 0
            AND `EffectAuraPeriod` = 0 AND `EffectChainAmplitude` = 1 AND `EffectTriggerSpell` = 0 AND `PvpMultiplier` = 1 AND `GroupSizeBasePointsCoefficient` = 1 AND `EffectBasePoints` = 12 AND `EffectMiscValue1` = 0 AND `ImplicitTarget1` = 6 AND `SpellID` = 950504 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `spell_categories` WHERE `ID` = 101594 AND `DefenseType` = 1 AND `SpellID` = 950504 AND `VerifiedBuild` = 71037)
        OR NOT EXISTS (SELECT 1 FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 950504 AND `locale` = 'enUS' AND `Blob` = CONCAT(X'00', _utf8mb4'Deals 12 Fire damage to the attacker.', X'0000') AND `VerifiedBuild` = 71037)
    THEN
        ROLLBACK;
        SELECT 'Blocked: the full Flameguard ownership records do not match. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

    DELETE FROM `hotfix_data` WHERE `Id` BETWEEN 99071070 AND 99071079 AND `VerifiedBuild` = 71037;
    DELETE FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 950504 AND `locale` = 'enUS' AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_categories` WHERE `ID` = 101594 AND `SpellID` = 950504 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_effect` WHERE `ID` = 101594 AND `SpellID` = 950504 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_misc` WHERE `ID` = 101594 AND `SpellID` = 950504 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_name` WHERE `ID` = 950504 AND `VerifiedBuild` = 71037;
    DELETE FROM `hotfix_blob` WHERE `TableHash` = 3776013982 AND `RecordId` = 1100503 AND `locale` = 'enUS' AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_aura_options` WHERE `ID` = 101592 AND `SpellID` = 1100503 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_effect` WHERE `ID` = 101592 AND `SpellID` = 1100503 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_misc` WHERE `ID` = 101592 AND `SpellID` = 1100503 AND `VerifiedBuild` = 71037;
    DELETE FROM `spell_name` WHERE `ID` = 1100503 AND `VerifiedBuild` = 71037;

    COMMIT;
    SELECT 'Removed Flameguard (1100503).' AS `WoWEditorSpell`;
END$$
DELIMITER ;

CALL `woweditor_uninstall_flameguard`();
DROP PROCEDURE `woweditor_uninstall_flameguard`;
