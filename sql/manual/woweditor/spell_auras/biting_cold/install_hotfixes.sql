-- Run the read-only World check first. Import this into HotfixDatabaseInfo
-- with worldserver stopped. Execute the whole file without --force.
DELIMITER $$
CREATE PROCEDURE `woweditor_install_biting_cold`()
change_spell: BEGIN
    DECLARE error_message TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 error_message = MESSAGE_TEXT;
        ROLLBACK;
        SELECT CONCAT('Failed and rolled back: ', error_message) AS `WoWEditorSpell`;
    END;

    START TRANSACTION;
    IF EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_name_locale` WHERE `ID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` IN (101590) OR `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` IN (101590) OR `SpellID` IN (1100501) OR `EffectTriggerSpell` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_aura_options` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_aura_restrictions` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_casting_requirements` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_categories` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_class_options` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_cooldowns` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_equipped_items` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_interrupts` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_levels` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_power` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_reagents` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_scaling` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_shapeshift` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_target_restrictions` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_totems` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_label` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `spell_x_spell_visual` WHERE `SpellID` IN (1100501))
        OR EXISTS (SELECT 1 FROM `skill_line_ability` WHERE `Spell` IN (1100501) OR `SupercedesSpell` IN (1100501))
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` BETWEEN 99071050 AND 99071053
            OR `UniqueId` BETWEEN 1901100510 AND 1901100513 OR (`TableHash`, `RecordId`) IN
            ((1187407512, 1100501), (3322146344, 101590), (4030871717, 101590), (3776013982, 1100501)))
        OR EXISTS (SELECT 1 FROM `hotfix_blob` WHERE (`TableHash`, `RecordId`) IN
            ((1187407512, 1100501), (3322146344, 101590), (4030871717, 101590), (3776013982, 1100501)))
        OR EXISTS (SELECT 1 FROM `hotfix_optional_data` WHERE (`TableHash`, `RecordId`) IN
            ((1187407512, 1100501), (3322146344, 101590), (4030871717, 101590), (3776013982, 1100501)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a Biting Cold spell, related record, or hotfix identifier is already in use. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

    IF EXISTS (SELECT 1 FROM `spell_cast_times` WHERE `ID` = 1 AND (`Base` <> 0 OR `Minimum` <> 0))
        OR EXISTS (SELECT 1 FROM `spell_duration` WHERE `ID` = 3 AND
            (`Duration` <> 60000 OR `MaxDuration` <> 60000 OR `DurationPerLevel` <> 0 OR `DurationPerResource` <> 0))
        OR EXISTS (SELECT 1 FROM `spell_range` WHERE `ID` = 1 AND
            (`Flags` <> 0 OR `RangeMin1` <> 0 OR `RangeMin2` <> 0 OR `RangeMax1` <> 0 OR `RangeMax2` <> 0))
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Status` = 2 AND (`TableHash`, `RecordId`) IN
            ((4256848486, 1), (3022256762, 3), (3763447452, 1)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a realm hotfix changes a stock cast, range, or duration record. Nothing changed.' AS `WoWEditorSpell`;
        LEAVE change_spell;
    END IF;

-- Periodic damage aura 3 on self. Misc marks it as a debuff with no threat.
    INSERT INTO `spell_name`
        (`ID`, `Name`, `VerifiedBuild`)
    VALUES (1100501, _utf8mb4'Biting Cold', 71037);

    INSERT INTO `spell_misc`
        (`ID`, `Attributes1`, `Attributes2`, `CastingTimeIndex`, `DurationIndex`, `RangeIndex`,
         `SchoolMask`, `SpellIconFileDataID`, `SpellID`, `VerifiedBuild`)
    VALUES (101590, 67108864, 1024, 1, 3, 1, 16, 135846, 1100501, 71037);

    INSERT INTO `spell_effect`
        (`ID`, `EffectIndex`, `Effect`, `EffectAura`, `EffectAuraPeriod`, `EffectChainAmplitude`,
         `EffectTriggerSpell`, `PvpMultiplier`, `GroupSizeBasePointsCoefficient`, `EffectBasePoints`, `EffectMiscValue1`, `ImplicitTarget1`, `SpellID`, `VerifiedBuild`)
    VALUES (101590, 0, 6, 3, 5000, 1, 0, 1, 1, 30, 0, 1, 1100501, 71037);

    INSERT INTO `hotfix_blob`
        (`TableHash`, `RecordId`, `locale`, `Blob`, `VerifiedBuild`)
    VALUES (3776013982, 1100501, 'enUS', CONCAT(X'00', _utf8mb4'Suffers 30 Frost damage every 5 seconds due to extreme cold.', X'00', _utf8mb4'Suffers 30 Frost damage every 5 seconds due to extreme cold.', X'00'), 71037);

    -- One push per record keeps all native hotfix identities independently visible.
    INSERT INTO `hotfix_data` (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) VALUES
        (99071050, 1901100510, 1187407512, 1100501, 1, 71037),
        (99071051, 1901100511, 3322146344, 101590, 1, 71037),
        (99071052, 1901100512, 4030871717, 101590, 1, 71037),
        (99071053, 1901100513, 3776013982, 1100501, 1, 71037);

    COMMIT;
    SELECT 'Installed Biting Cold (1100501).' AS `WoWEditorSpell`;
END$$
DELIMITER ;

CALL `woweditor_install_biting_cold`();
DROP PROCEDURE `woweditor_install_biting_cold`;
