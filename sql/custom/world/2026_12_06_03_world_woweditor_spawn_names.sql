-- The record identifier and its client cache identity remain reserved after deletion.
-- Do not cascade from creature: Creature::SaveToDB rewrites intact parent rows.
CREATE TABLE IF NOT EXISTS `woweditor_spawn_name` (
  `recordId` INT NOT NULL,
  `uniqueId` INT UNSIGNED NOT NULL,
  `guid` BIGINT UNSIGNED DEFAULT NULL,
  `entry` INT UNSIGNED DEFAULT NULL,
  `name` VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL,
  PRIMARY KEY (`recordId`),
  UNIQUE KEY `uq_woweditor_name_unique` (`uniqueId`),
  UNIQUE KEY `uq_woweditor_name_guid` (`guid`),
  CONSTRAINT `chk_woweditor_name_record` CHECK (`recordId` BETWEEN 12000 AND 32767),
  CONSTRAINT `chk_woweditor_name_unique` CHECK (`uniqueId` <> 0),
  CONSTRAINT `chk_woweditor_name_binding` CHECK (
    (`guid` IS NULL AND `entry` IS NULL AND `name` IS NULL)
    OR (`guid` IS NOT NULL AND `entry` IS NOT NULL AND `name` IS NOT NULL)
  )
) ENGINE=InnoDB;
