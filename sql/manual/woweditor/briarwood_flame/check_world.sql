-- Read-only. Run against WorldDatabaseInfo before importing the hotfixes.
-- The result must be empty. Any reported source claims Briarwood Flame's spell ID.
SELECT 'serverside_spell' AS `Source` FROM `serverside_spell` WHERE `Id` = 1100500
UNION SELECT 'serverside_spell_effect' FROM `serverside_spell_effect` WHERE `SpellID` = 1100500 OR `EffectTriggerSpell` = 1100500
UNION SELECT 'classic_spell_info' FROM `classic_spell_info` WHERE `spell_id` = 1100500
UNION SELECT 'classic_spell_effect' FROM `classic_spell_effect` WHERE `spell_id` = 1100500
UNION SELECT 'classic_spell_value' FROM `classic_spell_value` WHERE `spell_id` = 1100500
UNION SELECT 'classic_spell_cost' FROM `classic_spell_cost` WHERE `spell_id` = 1100500
UNION SELECT 'classic_spell_twin' FROM `classic_spell_twin` WHERE `spell_id` = 1100500 OR `vanilla_spell_id` = 1100500
UNION SELECT 'spell_custom_attr' FROM `spell_custom_attr` WHERE `entry` = 1100500
UNION SELECT 'spell_script_names' FROM `spell_script_names` WHERE `spell_id` IN (1100500, -1100500)
UNION SELECT 'spell_proc' FROM `spell_proc` WHERE `SpellId` IN (1100500, -1100500)
UNION SELECT 'spell_group' FROM `spell_group` WHERE `spell_id` = 1100500
UNION SELECT 'spell_linked_spell' FROM `spell_linked_spell`
    WHERE `spell_trigger` IN (1100500, -1100500) OR `spell_effect` IN (1100500, -1100500)
UNION SELECT 'spell_learn_spell' FROM `spell_learn_spell` WHERE `entry` = 1100500 OR `SpellID` = 1100500;
