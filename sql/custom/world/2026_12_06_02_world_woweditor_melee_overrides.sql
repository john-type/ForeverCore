-- Apply after the base WoWEditor spawn stat override migration.
-- NULL inherits the native melee range or swing time. Damage endpoints are stored in hundredths.
SET @woweditor_melee_ddl = IF(
  EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE()
    AND table_name = 'woweditor_creature_stat_override' AND column_name = 'meleeDamageMinX100'),
  'DO 0',
  'ALTER TABLE `woweditor_creature_stat_override` ADD COLUMN `meleeDamageMinX100` INT UNSIGNED DEFAULT NULL'
);
PREPARE woweditor_melee_stmt FROM @woweditor_melee_ddl;
EXECUTE woweditor_melee_stmt;
DEALLOCATE PREPARE woweditor_melee_stmt;

SET @woweditor_melee_ddl = IF(
  EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE()
    AND table_name = 'woweditor_creature_stat_override' AND column_name = 'meleeDamageMaxX100'),
  'DO 0',
  'ALTER TABLE `woweditor_creature_stat_override` ADD COLUMN `meleeDamageMaxX100` INT UNSIGNED DEFAULT NULL'
);
PREPARE woweditor_melee_stmt FROM @woweditor_melee_ddl;
EXECUTE woweditor_melee_stmt;
DEALLOCATE PREPARE woweditor_melee_stmt;

SET @woweditor_melee_ddl = IF(
  EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE()
    AND table_name = 'woweditor_creature_stat_override' AND column_name = 'meleeAttackTimeMs'),
  'DO 0',
  'ALTER TABLE `woweditor_creature_stat_override` ADD COLUMN `meleeAttackTimeMs` INT UNSIGNED DEFAULT NULL'
);
PREPARE woweditor_melee_stmt FROM @woweditor_melee_ddl;
EXECUTE woweditor_melee_stmt;
DEALLOCATE PREPARE woweditor_melee_stmt;
