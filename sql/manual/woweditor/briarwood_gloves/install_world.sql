-- Run manually in the realm's WorldDatabaseInfo database while worldserver is stopped.
START TRANSACTION;
SET @briarwood_item = 399589;
SET @briarwood_free = NOT (
    EXISTS (SELECT 1 FROM `classic_item_durability` WHERE `entry` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `classic_item_damage` WHERE `entry` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_template_addon` WHERE `Id` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_script_names` WHERE `Id` = @briarwood_item)
    OR EXISTS (SELECT 1 FROM `item_random_bonus_list_template` WHERE `Id` = @briarwood_item)
);
INSERT INTO `classic_item_durability` (`entry`, `max_durability`)
SELECT @briarwood_item, 25 WHERE @briarwood_free;
COMMIT;

SELECT IF(@briarwood_free, 'Installed Briarwood Gloves durability (399589).',
    'Blocked: a world definition for item 399589 already exists. Nothing changed.') AS `BriarwoodGloves`;
