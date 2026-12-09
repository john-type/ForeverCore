-- Run the read-only World check first. Import this into HotfixDatabaseInfo
-- with worldserver stopped. Execute the whole file without --force.
DELIMITER $$
CREATE PROCEDURE `woweditor_install_shirtless_fury`()
change_spell: BEGIN
    DECLARE error_message TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 error_message = MESSAGE_TEXT;
        ROLLBACK;
        SELECT CONCAT('Failed and rolled back: ', error_message) AS `WoWEditorSpell`;
    END;

    START TRANSACTION;
    IF EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_name_locale` WHERE `ID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` IN (101591) OR `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` IN (101591, 101593) OR `SpellID` IN (1100502) OR `EffectTriggerSpell` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_aura_options` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_aura_restrictions` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_casting_requirements` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_categories` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_class_options` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_cooldowns` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_equipped_items` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_interrupts` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_levels` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_power` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_reagents` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_scaling` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_shapeshift` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_target_restrictions` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_totems` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_label` WHERE `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `spell_x_spell_visual` WHERE `ID` IN (101591) OR `SpellID` IN (1100502))
        OR EXISTS (SELECT 1 FROM `skill_line_ability` WHERE `Spell` IN (1100502) OR `SupercedesSpell` IN (1100502))
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` BETWEEN 99071060 AND 99071065
            OR `UniqueId` BETWEEN 1901100520 AND 1901100525 OR (`TableHash`, `RecordId`) IN
            ((1187407512, 1100502), (3322146344, 101591), (4030871717, 101591), (4030871717, 101593),
             (666345498, 101591), (3776013982, 1100502)))
        OR EXISTS (SELECT 1 FROM `hotfix_blob` WHERE (`TableHash`, `RecordId`) IN
            ((1187407512, 1100502), (3322146344, 101591), (4030871717, 101591), (4030871717, 101593),
             (666345498, 101591), (3776013982, 1100502)))
        OR EXISTS (SELECT 1 FROM `hotfix_optional_data` WHERE (`TableHash`, `RecordId`) IN
            ((1187407512, 1100502), (3322146344, 101591), (4030871717, 101591), (4030871717, 101593),
             (666345498, 101591), (3776013982, 1100502)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a Shirtless Fury spell, related record, or hotfix identifier is already in use. Nothing changed.' AS `WoWEditorSpell`;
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

-- Aura 79 uses the physical school mask; aura 31 modifies unmounted run speed.
    INSERT INTO `spell_name`
        (`ID`, `Name`, `VerifiedBuild`)
    VALUES (1100502, _utf8mb4'Shirtless Fury', 71037);

    INSERT INTO `spell_misc`
        (`ID`, `CastingTimeIndex`, `DurationIndex`, `RangeIndex`, `SchoolMask`, `SpellIconFileDataID`, `SpellID`, `VerifiedBuild`)
    VALUES (101591, 1, 3, 1, 1, 136224, 1100502, 71037);

    INSERT INTO `spell_effect`
        (`ID`, `EffectIndex`, `Effect`, `EffectAura`, `EffectAuraPeriod`, `EffectChainAmplitude`,
         `EffectTriggerSpell`, `PvpMultiplier`, `GroupSizeBasePointsCoefficient`, `EffectBasePoints`, `EffectMiscValue1`, `ImplicitTarget1`, `SpellID`, `VerifiedBuild`)
    VALUES (101591, 0, 6, 79, 0, 1, 0, 1, 1, 50, 1, 1, 1100502, 71037);

    INSERT INTO `spell_effect`
        (`ID`, `EffectIndex`, `Effect`, `EffectAura`, `EffectAuraPeriod`, `EffectChainAmplitude`,
         `EffectTriggerSpell`, `PvpMultiplier`, `GroupSizeBasePointsCoefficient`, `EffectBasePoints`, `EffectMiscValue1`, `ImplicitTarget1`, `SpellID`, `VerifiedBuild`)
    VALUES (101593, 1, 6, 31, 0, 1, 0, 1, 1, 30, 0, 1, 1100502, 71037);

    INSERT INTO `spell_x_spell_visual`
        (`ID`, `SpellVisualID`, `Probability`, `Priority`, `SpellID`, `VerifiedBuild`)
    VALUES (101591, 870, 1, 1, 1100502, 71037);

    INSERT INTO `hotfix_blob`
        (`TableHash`, `RecordId`, `locale`, `Blob`, `VerifiedBuild`)
    VALUES (3776013982, 1100502, 'enUS', CONCAT(X'00', _utf8mb4'Physical damage dealt increased by 50% and movement speed increased by 30%.', X'00', _utf8mb4'Physical damage dealt increased by 50% and movement speed increased by 30%.', X'00'), 71037);

    -- One push per record keeps all native hotfix identities independently visible.
    INSERT INTO `hotfix_data` (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) VALUES
        (99071060, 1901100520, 1187407512, 1100502, 1, 71037),
        (99071061, 1901100521, 3322146344, 101591, 1, 71037),
        (99071062, 1901100522, 4030871717, 101591, 1, 71037),
        (99071063, 1901100523, 4030871717, 101593, 1, 71037),
        (99071064, 1901100524, 666345498, 101591, 1, 71037),
        (99071065, 1901100525, 3776013982, 1100502, 1, 71037);

    COMMIT;
    SELECT 'Installed Shirtless Fury (1100502).' AS `WoWEditorSpell`;
END$$
DELIMITER ;

CALL `woweditor_install_shirtless_fury`();
DROP PROCEDURE `woweditor_install_shirtless_fury`;
