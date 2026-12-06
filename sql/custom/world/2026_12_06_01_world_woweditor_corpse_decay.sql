-- Apply after 2026_12_06_00_world_woweditor_spawn_stat_overrides.sql.
-- Preserve existing overrides and let NULL keep the native realm corpse decay rules.
SET @woweditor_corpse_decay_ddl = IF(
  EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE()
    AND table_name = 'woweditor_creature_stat_override' AND column_name = 'corpseDecaySeconds'),
  'DO 0',
  'ALTER TABLE `woweditor_creature_stat_override` ADD COLUMN `corpseDecaySeconds` INT UNSIGNED DEFAULT NULL'
);
PREPARE woweditor_corpse_decay_stmt FROM @woweditor_corpse_decay_ddl;
EXECUTE woweditor_corpse_decay_stmt;
DEALLOCATE PREPARE woweditor_corpse_decay_stmt;
