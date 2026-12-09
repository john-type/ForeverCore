-- Manually run check_world.sql in the World database first, then import this
-- file into HotfixDatabaseInfo with worldserver stopped. Do not use --force.
DELIMITER $$
CREATE PROCEDURE `woweditor_install_briarwood_flame_1100500`()
install_spell: BEGIN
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
    IF EXISTS (SELECT 1 FROM `spell_name` WHERE `ID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_name_locale` WHERE `ID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_misc` WHERE `ID` = row_id OR `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_effect` WHERE `ID` = row_id OR `SpellID` = spell_id OR `EffectTriggerSpell` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_power` WHERE `ID` = row_id OR `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_categories` WHERE `ID` = row_id OR `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_cooldowns` WHERE `ID` = row_id OR `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_interrupts` WHERE `ID` = row_id OR `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_x_spell_visual` WHERE `ID` = row_id OR `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_aura_options` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_aura_restrictions` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_casting_requirements` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_class_options` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_equipped_items` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_levels` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_reagents` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_scaling` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_shapeshift` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_target_restrictions` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_totems` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `spell_label` WHERE `SpellID` = spell_id)
        OR EXISTS (SELECT 1 FROM `skill_line_ability` WHERE `Spell` = spell_id OR `SupercedesSpell` = spell_id)
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Id` BETWEEN 99071037 AND 99071045
            OR `UniqueId` BETWEEN 1901100500 AND 1901100508
            OR (`RecordId` = spell_id AND `TableHash` IN (1187407512, 3776013982))
            OR (`RecordId` = row_id AND `TableHash` IN (3322146344, 4030871717, 2712461791, 3689412649, 4193483863, 1720692227, 666345498)))
        OR EXISTS (SELECT 1 FROM `hotfix_blob` WHERE
            (`RecordId` = spell_id AND `TableHash` IN (1187407512, 3776013982))
            OR (`RecordId` = row_id AND `TableHash` IN (3322146344, 4030871717, 2712461791, 3689412649, 4193483863, 1720692227, 666345498)))
        OR EXISTS (SELECT 1 FROM `hotfix_optional_data` WHERE
            (`RecordId` = spell_id AND `TableHash` IN (1187407512, 3776013982))
            OR (`RecordId` = row_id AND `TableHash` IN (3322146344, 4030871717, 2712461791, 3689412649, 4193483863, 1720692227, 666345498)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a Briarwood Flame spell, related record, or hotfix identifier already exists. Nothing changed.' AS `BriarwoodFlame`;
        LEAVE install_spell;
    END IF;

    -- A realm override of a stock donor must not silently change this experiment.
    IF EXISTS (SELECT 1 FROM `spell_cast_times` WHERE `ID` = 5 AND (`Base` <> 2000 OR `Minimum` <> 2000))
        OR EXISTS (SELECT 1 FROM `spell_range` WHERE `ID` = 4 AND
            (`Flags` <> 0 OR `RangeMin1` <> 0 OR `RangeMin2` <> 0 OR `RangeMax1` <> 30 OR `RangeMax2` <> 30))
        OR EXISTS (SELECT 1 FROM `hotfix_data` WHERE `Status` = 2 AND
            ((`TableHash` = 4256848486 AND `RecordId` = 5) OR (`TableHash` = 3763447452 AND `RecordId` = 4)))
    THEN
        ROLLBACK;
        SELECT 'Blocked: a realm hotfix changes the stock cast time or range. Nothing changed.' AS `BriarwoodFlame`;
        LEAVE install_spell;
    END IF;

    INSERT INTO `spell_name` (`ID`, `Name`, `VerifiedBuild`)
    VALUES (spell_id, 'Briarwood Flame', client_build);

    -- Stock cast time 5 (2000 ms), range 4 (30 yards) and Fireball icon 135812.
    -- The 24-yard-per-second missile speed is also from Fireball (133).
    INSERT INTO `spell_misc`
        (`ID`, `CastingTimeIndex`, `RangeIndex`, `SchoolMask`, `Speed`, `SpellIconFileDataID`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 5, 4, 4, 24, 135812, spell_id, client_build);

    -- Effect 2 (school damage), target 6 (explicit hostile unit).
    -- The server rounds 87.5 to 87 or 88 before multiplying by [0.865, 1.135].
    -- Its final fractional rounding gives 75 to 100 inclusive. There is no
    -- spell-power, attack-power, per-level or resource coefficient.
    INSERT INTO `spell_effect`
        (`ID`, `Effect`, `EffectChainAmplitude`, `PvpMultiplier`, `Variance`, `GroupSizeBasePointsCoefficient`,
         `EffectBasePoints`, `ImplicitTarget1`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 2, 1, 1, 0.27, 1, 87.5, 6, spell_id, client_build);

    INSERT INTO `spell_power` (`ID`, `ManaCost`, `PowerType`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 50, 0, spell_id, client_build);

    -- Magic defense, silence prevention, the normal spell GCD and Fireball interrupts.
    INSERT INTO `spell_categories` (`ID`, `DefenseType`, `PreventionType`, `StartRecoveryCategory`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 1, 1, 133, spell_id, client_build);
    INSERT INTO `spell_cooldowns` (`ID`, `StartRecoveryTime`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 1500, spell_id, client_build);
    INSERT INTO `spell_interrupts` (`ID`, `InterruptFlags`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 15, spell_id, client_build);

    INSERT INTO `spell_x_spell_visual` (`ID`, `SpellVisualID`, `Probability`, `Priority`, `SpellID`, `VerifiedBuild`)
    VALUES (row_id, 67, 1, 1, spell_id, client_build);

    -- Client-only Spell.db2. The wire record has three NUL-terminated strings
    -- in order: rank subtext, description, aura description. The manifest carries the ID.
    INSERT INTO `hotfix_blob` (`TableHash`, `RecordId`, `locale`, `Blob`, `VerifiedBuild`)
    VALUES (3776013982, spell_id, 'enUS',
        CONCAT(X'00', _utf8mb4'Hurls a bolt of flame at the enemy, causing 75 to 100 Fire damage.', X'0000'), client_build);

    -- Give each native record a separate push, as the server advertises only
    -- the first record's unique identity for each push ID.
    INSERT INTO `hotfix_data` (`Id`, `UniqueId`, `TableHash`, `RecordId`, `Status`, `VerifiedBuild`) VALUES
        (99071037, 1901100500, 1187407512, spell_id, 1, client_build), -- SpellName
        (99071038, 1901100501, 3322146344, row_id, 1, client_build), -- SpellMisc
        (99071039, 1901100502, 4030871717, row_id, 1, client_build), -- SpellEffect
        (99071040, 1901100503, 2712461791, row_id, 1, client_build), -- SpellPower
        (99071041, 1901100504, 3689412649, row_id, 1, client_build), -- SpellCategories
        (99071042, 1901100505, 4193483863, row_id, 1, client_build), -- SpellCooldowns
        (99071043, 1901100506, 1720692227, row_id, 1, client_build), -- SpellInterrupts
        (99071044, 1901100507,  666345498, row_id, 1, client_build), -- SpellXSpellVisual
        (99071045, 1901100508, 3776013982, spell_id, 1, client_build); -- Spell (description blob)

    COMMIT;
    SELECT 'Installed Briarwood Flame (1100500) with 9 native hotfix records.' AS `BriarwoodFlame`;
END$$
DELIMITER ;

CALL `woweditor_install_briarwood_flame_1100500`();
DROP PROCEDURE `woweditor_install_briarwood_flame_1100500`;
