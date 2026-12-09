-- Run the read-only World check first. Import this into HotfixDatabaseInfo
-- with worldserver stopped. Execute the whole file without --force.
DELIMITER $$
CREATE PROCEDURE `woweditor_install_flameguard`()
change_spell: BEGIN
    DECLARE error_message TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 error_message = MESSAGE_TEXT;
        ROLLBACK;
        SELECT CONCAT('Failed and rolled back: ', error_message) AS `WoWEditorSpell`;
    END;

    START TRANSACTION;
    IF EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_name_locale` WHERE `ID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` IN (101592, 101594) OR `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` IN (101592, 101594) OR `SpellID` IN (1100503, 950504) OR `EffectTriggerSpell` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_aura_options` WHERE `ID` IN (101592) OR `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_aura_restrictions` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_casting_requirements` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_categories` WHERE `ID` IN (101594) OR `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_class_options` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_cooldowns` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_equipped_items` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_interrupts` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_levels` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_power` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_reagents` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_scaling` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_shapeshift` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_target_restrictions` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_totems` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_label` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `spell_x_spell_visual` WHERE `SpellID` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `skill_line_ability` WHERE `Spell` IN (1100503, 950504) OR `SupercedesSpell` IN (1100503, 950504))
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` BETWEEN 99071070 AND 99071079
            OR `UniqueId` BETWEEN 1901100530 AND 1901100539 OR (`TableHash`, `RecordId`) IN
            ((1187407512, 1100503), (3322146344, 101592), (4030871717, 101592), (4096770149, 101592),
             (3776013982, 1100503), (1187407512, 950504), (3322146344, 101594), (4030871717, 101594),
             (3689412649, 101594), (3776013982, 950504)))
        OR EXISTS (SELECT 1 FROM `hotfix_blob` WHERE (`TableHash`, `RecordId`) IN
            ((1187407512, 1100503), (3322146344, 101592), (4030871717, 101592), (4096770149, 101592),
             (3776013982, 1100503), (1187407512, 950504), (3322146344, 101594), (4030871717, 101594),
             (3689412649, 101594), (3776013982, 950504)))
        OR EXISTS (SELECT 1 FROM `hotfix_optional_data` WHERE (`TableHash`, `RecordId`) IN
            ((1187407512, 1100503), (3322146344, 101592), (4030871717, 101592), (4096770149, 101592),
             (3776013982, 1100503), (1187407512, 950504), (3322146344, 101594), (4030871717, 101594),
             (3689412649, 101594), (3776013982, 950504)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a Flameguard spell, related record, or hotfix identifier is already in use. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

    IF EXISTS (SELECT 1 FROM `spell_cast_times` WHERE `ID` = 1 AND (`Base` <> 0 OR `Minimum` <> 0))
        OR EXISTS (SELECT 1 FROM `spell_duration` WHERE `ID` = 30 AND
            (`Duration` <> 1800000 OR `MaxDuration` <> 1800000 OR `DurationPerLevel` <> 0 OR `DurationPerResource` <> 0))
        OR EXISTS (SELECT 1 FROM `spell_range` WHERE `ID` = 1 AND
            (`Flags` <> 0 OR `RangeMin1` <> 0 OR `RangeMin2` <> 0 OR `RangeMax1` <> 0 OR `RangeMax2` <> 0))
        OR EXISTS (SELECT 1 FROM `spell_range` WHERE `ID` = 6 AND
            (`Flags` <> 0 OR `RangeMin1` <> 0 OR `RangeMin2` <> 0 OR `RangeMax1` <> 100 OR `RangeMax2` <> 100))
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Status` = 2 AND (`TableHash`, `RecordId`) IN
            ((4256848486, 1), (3022256762, 30), (3763447452, 1), (3763447452, 6)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a realm hotfix changes a stock cast, range, or duration record. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

-- Aura 42 procs on taken melee swings (mask 8). The harmful helper checks the
-- attacker's immunity and mitigation and never needs to be learned.
    INSERT INTO `spell_name`
        (`ID`, `Name`, `VerifiedBuild`)
    VALUES (1100503, _utf8mb4'Flameguard', 71037);

    INSERT INTO `spell_misc`
        (`ID`, `CastingTimeIndex`, `DurationIndex`, `RangeIndex`, `SchoolMask`, `SpellIconFileDataID`, `SpellID`, `VerifiedBuild`)
    VALUES (101592, 1, 30, 1, 4, 135806, 1100503, 71037);

    INSERT INTO `spell_effect`
        (`ID`, `EffectIndex`, `Effect`, `EffectAura`, `EffectAuraPeriod`, `EffectChainAmplitude`,
         `EffectTriggerSpell`, `PvpMultiplier`, `GroupSizeBasePointsCoefficient`, `EffectBasePoints`, `EffectMiscValue1`, `ImplicitTarget1`, `SpellID`, `VerifiedBuild`)
    VALUES (101592, 0, 6, 42, 0, 1, 950504, 1, 1, 0, 0, 1, 1100503, 71037);

    INSERT INTO `spell_aura_options`
        (`ID`, `ProcChance`, `ProcTypeMask1`, `SpellID`, `VerifiedBuild`)
    VALUES (101592, 100, 8, 1100503, 71037);

    INSERT INTO `hotfix_blob`
        (`TableHash`, `RecordId`, `locale`, `Blob`, `VerifiedBuild`)
    VALUES (3776013982, 1100503, 'enUS', CONCAT(X'00', _utf8mb4'Deals 12 Fire damage to melee attackers.', X'00', _utf8mb4'Deals 12 Fire damage to melee attackers.', X'00'), 71037);

    INSERT INTO `spell_name`
        (`ID`, `Name`, `VerifiedBuild`)
    VALUES (950504, _utf8mb4'Flameguard', 71037);

    INSERT INTO `spell_misc`
        (`ID`, `Attributes2`, `Attributes3`, `Attributes4`, `Attributes5`, `CastingTimeIndex`,
         `DurationIndex`, `RangeIndex`, `SchoolMask`, `SpellIconFileDataID`, `SpellID`, `VerifiedBuild`)
    VALUES (101594, 128, 536870912, 262144, 16384, 1, 0, 6, 4, 135806, 950504, 71037);

    INSERT INTO `spell_effect`
        (`ID`, `EffectIndex`, `Effect`, `EffectAura`, `EffectAuraPeriod`, `EffectChainAmplitude`,
         `EffectTriggerSpell`, `PvpMultiplier`, `GroupSizeBasePointsCoefficient`, `EffectBasePoints`, `EffectMiscValue1`, `ImplicitTarget1`, `SpellID`, `VerifiedBuild`)
    VALUES (101594, 0, 2, 0, 0, 1, 0, 1, 1, 12, 0, 6, 950504, 71037);

    INSERT INTO `spell_categories`
        (`ID`, `DefenseType`, `SpellID`, `VerifiedBuild`)
    VALUES (101594, 1, 950504, 71037);

    INSERT INTO `hotfix_blob`
        (`TableHash`, `RecordId`, `locale`, `Blob`, `VerifiedBuild`)
    VALUES (3776013982, 950504, 'enUS', CONCAT(X'00', _utf8mb4'Deals 12 Fire damage to the attacker.', X'0000'), 71037);

    -- One push per record keeps all native hotfix identities independently visible.
    INSERT INTO `hotfix_data` (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) VALUES
        (99071070, 1901100530, 1187407512, 1100503, 1, 71037),
        (99071071, 1901100531, 3322146344, 101592, 1, 71037),
        (99071072, 1901100532, 4030871717, 101592, 1, 71037),
        (99071073, 1901100533, 4096770149, 101592, 1, 71037),
        (99071074, 1901100534, 3776013982, 1100503, 1, 71037),
        (99071075, 1901100535, 1187407512, 950504, 1, 71037),
        (99071076, 1901100536, 3322146344, 101594, 1, 71037),
        (99071077, 1901100537, 4030871717, 101594, 1, 71037),
        (99071078, 1901100538, 3689412649, 101594, 1, 71037),
        (99071079, 1901100539, 3776013982, 950504, 1, 71037);

    COMMIT;
    SELECT 'Installed Flameguard (1100503).' AS `WoWEditorSpell`;
END$$
DELIMITER ;

CALL `woweditor_install_flameguard`();
DROP PROCEDURE `woweditor_install_flameguard`;
