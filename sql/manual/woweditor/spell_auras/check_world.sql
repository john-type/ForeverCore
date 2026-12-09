-- Read-only. Run against WorldDatabaseInfo before installing one of the auras.
-- A result blocks only the listed SpellID. Flameguard also owns helper 950504.
WITH `candidate` (`SpellID`) AS (
    SELECT 1100501 UNION ALL SELECT 1100502 UNION ALL SELECT 1100503 UNION ALL SELECT 950504
)
SELECT `SpellID`, 'serverside_spell' AS `Source` FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `serverside_spell` WHERE `Id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'serverside_spell_effect' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `serverside_spell_effect` AS s WHERE s.`SpellID` = c.`SpellID` OR s.`EffectTriggerSpell` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'classic_spell_info' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `classic_spell_info` WHERE `spell_id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'classic_spell_effect' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `classic_spell_effect` WHERE `spell_id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'classic_spell_value' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `classic_spell_value` WHERE `spell_id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'classic_spell_cost' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `classic_spell_cost` WHERE `spell_id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'classic_spell_twin' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `classic_spell_twin` WHERE `spell_id` = c.`SpellID` OR `vanilla_spell_id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'spell_custom_attr' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `spell_custom_attr` WHERE `entry` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'spell_script_names' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `spell_script_names` WHERE `spell_id` IN (c.`SpellID`, -c.`SpellID`))
UNION ALL SELECT `SpellID`, 'spell_proc' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `spell_proc` AS s WHERE s.`SpellId` IN (c.`SpellID`, -c.`SpellID`))
UNION ALL SELECT `SpellID`, 'spell_group' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `spell_group` WHERE `spell_id` = c.`SpellID`)
UNION ALL SELECT `SpellID`, 'spell_linked_spell' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `spell_linked_spell` WHERE `spell_trigger` IN (c.`SpellID`, -c.`SpellID`)
        OR `spell_effect` IN (c.`SpellID`, -c.`SpellID`))
UNION ALL SELECT `SpellID`, 'spell_learn_spell' FROM `candidate` AS c
    WHERE EXISTS (SELECT 1 FROM `spell_learn_spell` AS s WHERE s.`entry` = c.`SpellID` OR s.`SpellID` = c.`SpellID`)
ORDER BY `SpellID`, `Source`;
