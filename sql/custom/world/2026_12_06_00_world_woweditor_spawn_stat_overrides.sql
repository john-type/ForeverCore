-- Optional, spawn-specific overrides for creatures placed in the WoW Editor.
-- No foreign key cascade: Creature::SaveToDB rewrites the parent row when editing an existing spawn.
CREATE TABLE IF NOT EXISTS `woweditor_creature_stat_override` (
  `guid` BIGINT UNSIGNED NOT NULL,
  `level` TINYINT UNSIGNED DEFAULT NULL,
  `maxHealth` INT UNSIGNED DEFAULT NULL,
  `maxMana` INT UNSIGNED DEFAULT NULL,
  `armor` INT UNSIGNED DEFAULT NULL,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
