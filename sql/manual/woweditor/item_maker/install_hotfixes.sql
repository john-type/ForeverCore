-- Run in the realm's HotfixDatabaseInfo database to enable WoWEditor Item Maker.
CREATE TABLE IF NOT EXISTS `woweditor_item` (
    `itemId` INT UNSIGNED NOT NULL,
    `appearanceId` INT UNSIGNED NOT NULL,
    `firstPushId` INT NOT NULL,
    `firstUniqueSeed` INT UNSIGNED NOT NULL,
    `creatorAccount` INT UNSIGNED DEFAULT NULL,
    `requestKey` VARBINARY(48) DEFAULT NULL,
    `origin` TINYINT UNSIGNED NOT NULL COMMENT '0 authored, 1 Briarwood, 2 Oakwood',
    `donorItemId` INT UNSIGNED DEFAULT NULL,
    `durabilityOverride` SMALLINT UNSIGNED DEFAULT NULL,
    `draft` VARBINARY(1024) DEFAULT NULL,
    `createdAt` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`itemId`),
    UNIQUE KEY `uq_woweditor_item_appearance` (`appearanceId`),
    UNIQUE KEY `uq_woweditor_item_push` (`firstPushId`),
    UNIQUE KEY `uq_woweditor_item_seed` (`firstUniqueSeed`),
    UNIQUE KEY `uq_woweditor_item_request` (`creatorAccount`, `requestKey`)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `woweditor_item_allocator` (
    `id` TINYINT UNSIGNED NOT NULL,
    `nextItemId` INT UNSIGNED NOT NULL,
    `nextAppearanceId` INT UNSIGNED NOT NULL,
    `nextPushId` INT NOT NULL,
    `nextUniqueSeed` INT UNSIGNED NOT NULL,
    PRIMARY KEY (`id`)
) ENGINE=InnoDB;

-- Keep existing allocation progress when running the installer again.
INSERT INTO `woweditor_item_allocator` (`id`, `nextItemId`, `nextAppearanceId`, `nextPushId`, `nextUniqueSeed`)
VALUES (1, 399600, 399600, 28000000, 1910000000)
ON DUPLICATE KEY UPDATE `id` = `id`;
