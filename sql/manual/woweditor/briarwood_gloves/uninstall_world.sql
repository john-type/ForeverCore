-- Use only for a successful installation after every item 399589 instance is gone.
START TRANSACTION;
DELETE FROM `classic_item_durability` WHERE `entry` = 399589 AND `max_durability` = 25;
SET @briarwood_removed = ROW_COUNT();
COMMIT;

SELECT IF(@briarwood_removed = 1, 'Removed Briarwood Gloves durability (399589).',
    'No matching Briarwood durability row found. Nothing changed.') AS `BriarwoodGloves`;
