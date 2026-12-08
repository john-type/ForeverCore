-- Use only for a successful installation after every item 399589 instance is gone.
-- Remove the unadopted hotfixes first. This script accepts their successful removal
-- in the same session or an explicit SET @briarwood_hotfix_removed = 1 in a separate World session.
START TRANSACTION;
SET @briarwood_confirmed = COALESCE(@briarwood_hotfix_removed, 0) = 1;
SET @briarwood_hotfix_removed = 0;
DELETE FROM `classic_item_durability` WHERE @briarwood_confirmed AND `entry` = 399589 AND `max_durability` = 25;
SET @briarwood_removed = ROW_COUNT();
COMMIT;

SELECT CASE
    WHEN NOT @briarwood_confirmed THEN 'Blocked: Briarwood hotfix removal was not confirmed. Nothing changed.'
    WHEN @briarwood_removed = 1 THEN 'Removed Briarwood Gloves durability (399589).'
    ELSE 'No matching Briarwood durability row found. Nothing changed.'
END AS `BriarwoodGloves`;
