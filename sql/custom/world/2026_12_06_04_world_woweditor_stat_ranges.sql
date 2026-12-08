-- Apply after 2026_12_06_00_world_woweditor_spawn_stat_overrides.sql.
-- NULL inherits the native value. A zero Mana or Armor endpoint is an explicit override.
-- Leave existing scalar overrides in place. Add any missing columns in one ALTER.
SET @woweditor_stat_range_columns = (
  SELECT GROUP_CONCAT(CONCAT('ADD COLUMN `', requested.column_name, '` ', requested.column_type,
    ' UNSIGNED DEFAULT NULL') ORDER BY requested.ordinal SEPARATOR ', ')
  FROM (
    SELECT 1 AS ordinal, 'levelMin' AS column_name, 'TINYINT' AS column_type
    UNION ALL SELECT 2, 'levelMax', 'TINYINT'
    UNION ALL SELECT 3, 'healthAtMinLevel', 'INT'
    UNION ALL SELECT 4, 'healthAtMaxLevel', 'INT'
    UNION ALL SELECT 5, 'manaAtMinLevel', 'INT'
    UNION ALL SELECT 6, 'manaAtMaxLevel', 'INT'
    UNION ALL SELECT 7, 'armorAtMinLevel', 'INT'
    UNION ALL SELECT 8, 'armorAtMaxLevel', 'INT'
  ) requested
  LEFT JOIN information_schema.columns existing ON existing.table_schema = DATABASE()
    AND existing.table_name = 'woweditor_creature_stat_override' AND existing.column_name = requested.column_name
  WHERE existing.column_name IS NULL
);
SET @woweditor_stat_range_ddl = IFNULL(CONCAT('ALTER TABLE `woweditor_creature_stat_override` ', @woweditor_stat_range_columns), 'DO 0');
PREPARE woweditor_stat_range_stmt FROM @woweditor_stat_range_ddl;
EXECUTE woweditor_stat_range_stmt;
DEALLOCATE PREPARE woweditor_stat_range_stmt;
