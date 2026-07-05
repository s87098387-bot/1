-- ===========================================================
-- 基于AIGC的情绪愈疗助手 - 数据库 Schema (V1.1)
-- 兼容 MySQL 8.0+ / 字符集 utf8mb4 / 引擎 InnoDB
--
-- 时区策略 (V1.1 统一)：
--   本 Schema 所有 DATETIME 字段默认存储 GMT+8 北京时间。
--   docker-compose MySQL 服务须设置 `TZ=Asia/Shanghai` 环境变量，
--   或在容器内 SET GLOBAL time_zone = '+08:00'，保证 NOW() / CURRENT_TIMESTAMP
--   始终返回北京时间。应用层不在 SQL 中做时区转换。
--
-- V1.1 变更要点：
--   1. User 表新增 login_fail_count / lockout_until 字段（PRD AC-F001-5）
--   2. 新增 user_session 表存 refresh_token 哈希（PRD §3.2.1 登出失效）
--   3. Resource.url 改 NULL + 新增 content 字段（适配 article 类型）
--   4. KnowledgeDocument 加 idx_title 索引（管理员按标题搜索）
--
-- 来源：docs/architecture/系统架构设计说明书.md §5.4
-- 种子数据：本文件不含 INSERT，admin 种子由 db/init_db.py 用 bcrypt 实时生成
-- ===========================================================

CREATE DATABASE IF NOT EXISTS emotion_db
    DEFAULT CHARACTER SET utf8mb4
    DEFAULT COLLATE utf8mb4_unicode_ci;

USE emotion_db;

-- 强制会话时区为 GMT+8（V1.1 增强：避免 CURRENT_TIMESTAMP 漂移）
SET time_zone = '+08:00';

-- 关闭外键检查（建表阶段）
SET FOREIGN_KEY_CHECKS = 0;

-- ===========================================================
-- 1. User 用户表
-- ===========================================================
DROP TABLE IF EXISTS `user`;
CREATE TABLE `user` (
    `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '主键',
    `username`         VARCHAR(20)     NOT NULL                COMMENT '用户名',
    `password_hash`    VARCHAR(255)    NOT NULL                COMMENT 'bcrypt 哈希',
    `nickname`         VARCHAR(20)     NULL                    COMMENT '昵称',
    `avatar_url`       VARCHAR(255)    NULL                    COMMENT '头像 URL',
    `age_confirmed`    BOOLEAN         NOT NULL DEFAULT FALSE  COMMENT '已满 14 承诺',
    `is_disabled`      BOOLEAN         NOT NULL DEFAULT FALSE  COMMENT '是否禁用',
    `is_deleted`       BOOLEAN         NOT NULL DEFAULT FALSE  COMMENT '软删',
    `login_fail_count` INT UNSIGNED    NOT NULL DEFAULT 0     COMMENT '连续登录失败计数（PRD AC-F001-5）',
    `lockout_until`    DATETIME        NULL                    COMMENT '锁定截止时间（NULL=未锁定）',
    `created_at`       DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`       DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    `last_login_at`    DATETIME        NULL,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_username` (`username`),
    KEY `idx_status` (`is_deleted`, `is_disabled`),
    KEY `idx_lockout_until` (`lockout_until`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户表';

-- ===========================================================
-- 2. UserProfile 用户资料表（1:1）
-- ===========================================================
DROP TABLE IF EXISTS `user_profile`;
CREATE TABLE `user_profile` (
    `user_id`                BIGINT UNSIGNED NOT NULL          COMMENT '用户 ID',
    `bio`                    TEXT            NULL              COMMENT '个性签名',
    `allow_emergency_notify` BOOLEAN         NOT NULL DEFAULT TRUE,
    `age_recheck_passed_at`  DATETIME        NULL,
    `mbti_type`              VARCHAR(4)      NULL              COMMENT '16 类型枚举',
    `mbti_dimensions`        JSON            NULL              COMMENT '4 维度百分比',
    `mbti_completed_at`      DATETIME        NULL,
    `updated_at`             DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`user_id`),
    KEY `idx_mbti_type` (`mbti_type`),
    CONSTRAINT `fk_profile_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户资料';

-- ===========================================================
-- 3. EmergencyContact 紧急联系人表
-- ===========================================================
DROP TABLE IF EXISTS `emergency_contact`;
CREATE TABLE `emergency_contact` (
    `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`    BIGINT UNSIGNED NOT NULL,
    `name`       VARCHAR(20)     NOT NULL,
    `relation`   VARCHAR(10)     NOT NULL,
    `email`      VARCHAR(100)    NOT NULL,
    `phone`      VARCHAR(20)     NULL,
    `created_at` DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_user` (`user_id`),
    CONSTRAINT `fk_contact_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='紧急联系人';

-- ===========================================================
-- 4. Conversation 会话表
-- ===========================================================
DROP TABLE IF EXISTS `conversation`;
CREATE TABLE `conversation` (
    `id`                   BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`              BIGINT UNSIGNED NOT NULL,
    `title`                VARCHAR(100)    NOT NULL DEFAULT '新会话',
    `summary`              TEXT            NULL,
    `summary_message_count` INT            NOT NULL DEFAULT 0,
    `is_deleted`           BOOLEAN         NOT NULL DEFAULT FALSE,
    `created_at`           DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `last_message_at`      DATETIME        NULL,
    PRIMARY KEY (`id`),
    KEY `idx_user_lastmsg` (`user_id`, `last_message_at` DESC),
    KEY `idx_deleted` (`is_deleted`),
    CONSTRAINT `fk_conv_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='会话';

-- ===========================================================
-- 5. Message 消息表
-- ===========================================================
DROP TABLE IF EXISTS `message`;
CREATE TABLE `message` (
    `id`              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `conversation_id` BIGINT UNSIGNED NOT NULL,
    `role`            ENUM('user','assistant','system') NOT NULL,
    `content`         TEXT            NOT NULL,
    `emotion_label`   VARCHAR(20)     NULL,
    `emotion_score`   DECIMAL(4,3)    NULL,
    `sequence_no`     INT             NOT NULL,
    `token_count`     INT             NULL,
    `is_deleted`      BOOLEAN         NOT NULL DEFAULT FALSE,
    `created_at`      DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_conv_seq` (`conversation_id`, `sequence_no`),
    KEY `idx_role_time` (`role`, `created_at`),
    CONSTRAINT `fk_msg_conv` FOREIGN KEY (`conversation_id`) REFERENCES `conversation` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='消息';

-- ===========================================================
-- 6. EmotionRecord 情绪记录表
-- ===========================================================
DROP TABLE IF EXISTS `emotion_record`;
CREATE TABLE `emotion_record` (
    `id`                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`           BIGINT UNSIGNED NOT NULL,
    `source_message_id` BIGINT UNSIGNED NOT NULL,
    `emotion_type`      VARCHAR(20)     NOT NULL,
    `confidence`        DECIMAL(4,3)    NOT NULL,
    `created_at`        DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_user_time` (`user_id`, `created_at` DESC),
    KEY `idx_msg` (`source_message_id`),
    CONSTRAINT `fk_emo_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE,
    CONSTRAINT `fk_emo_msg` FOREIGN KEY (`source_message_id`) REFERENCES `message` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='情绪记录';

-- ===========================================================
-- 7. RiskEvent 风险事件表
-- ===========================================================
DROP TABLE IF EXISTS `risk_event`;
CREATE TABLE `risk_event` (
    `id`                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`           BIGINT UNSIGNED NOT NULL,
    `message_id`        BIGINT UNSIGNED NOT NULL,
    `severity`          ENUM('low','medium','high','critical') NOT NULL,
    `status`            ENUM('pending','confirmed','handling','resolved','false_positive','age_recheck_pending','redirected_to_hotline')
                                      NOT NULL DEFAULT 'pending',
    `reason`            TEXT            NOT NULL,
    `action_taken`      TEXT            NULL,
    `notified_contacts` JSON            NULL,
    `handler_id`        BIGINT UNSIGNED NULL,
    `created_at`        DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `handled_at`        DATETIME        NULL,
    PRIMARY KEY (`id`),
    KEY `idx_user_sev_time` (`user_id`, `severity`, `created_at` DESC),
    KEY `idx_status_time` (`status`, `created_at`),
    KEY `idx_msg` (`message_id`),
    KEY `idx_handler` (`handler_id`),
    CONSTRAINT `fk_risk_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE,
    CONSTRAINT `fk_risk_msg` FOREIGN KEY (`message_id`) REFERENCES `message` (`id`) ON DELETE CASCADE,
    CONSTRAINT `fk_risk_admin` FOREIGN KEY (`handler_id`) REFERENCES `admin_user` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='风险事件';

-- ===========================================================
-- 8. EmailArtifact 邮件落地产物表
-- ===========================================================
DROP TABLE IF EXISTS `email_artifact`;
CREATE TABLE `email_artifact` (
    `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `risk_event_id`    BIGINT UNSIGNED NOT NULL,
    `file_path`        VARCHAR(500)    NOT NULL,
    `recipient_email`  VARCHAR(100)    NOT NULL,
    `subject`          VARCHAR(200)    NOT NULL,
    `body_preview`     VARCHAR(500)    NULL,
    `status`           ENUM('success','failed','pending') NOT NULL DEFAULT 'pending',
    `retry_count`      INT             NOT NULL DEFAULT 0,
    `error_msg`        TEXT            NULL,
    `created_at`       DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_event` (`risk_event_id`),
    KEY `idx_status` (`status`),
    CONSTRAINT `fk_email_risk` FOREIGN KEY (`risk_event_id`) REFERENCES `risk_event` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='邮件落地';

-- ===========================================================
-- 9. KnowledgeDocument 知识文档表
-- ===========================================================
DROP TABLE IF EXISTS `knowledge_document`;
CREATE TABLE `knowledge_document` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `title`       VARCHAR(200)    NOT NULL,
    `content`     LONGTEXT        NOT NULL,
    `file_url`    VARCHAR(500)    NULL,
    `version`     INT             NOT NULL DEFAULT 1,
    `status`      ENUM('pending','indexed','archived') NOT NULL DEFAULT 'pending',
    `operator_id` BIGINT UNSIGNED NULL,
    `created_at`  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_status_updated` (`status`, `updated_at`),
    KEY `idx_operator` (`operator_id`),
    KEY `idx_title` (`title`),
    CONSTRAINT `fk_doc_admin` FOREIGN KEY (`operator_id`) REFERENCES `admin_user` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='知识文档';

-- ===========================================================
-- 10. KnowledgeChunk 知识切片表
-- ===========================================================
DROP TABLE IF EXISTS `knowledge_chunk`;
CREATE TABLE `knowledge_chunk` (
    `id`                  BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `doc_id`              BIGINT UNSIGNED NOT NULL,
    `chunk_index`         INT             NOT NULL,
    `content`             TEXT            NOT NULL,
    `embedding_vector_id` VARCHAR(100)    NOT NULL,
    `char_count`          INT             NOT NULL,
    `created_at`          DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_doc_chunk` (`doc_id`, `chunk_index`),
    KEY `idx_vector_id` (`embedding_vector_id`),
    CONSTRAINT `fk_chunk_doc` FOREIGN KEY (`doc_id`) REFERENCES `knowledge_document` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='知识切片';

-- ===========================================================
-- 11. Resource 愈疗资源表
-- ===========================================================
DROP TABLE IF EXISTS `resource`;
CREATE TABLE `resource` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `title`       VARCHAR(100)    NOT NULL,
    `type`        ENUM('music','meditation','article','breathing') NOT NULL,
    `url`         VARCHAR(500)    NULL                    COMMENT '资源 URL（音乐/冥想/呼吸训练必填，文章可空）',
    `content`     MEDIUMTEXT      NULL                    COMMENT '文章正文 Markdown（仅 article 类型，与 url 二选一）',
    `cover_url`   VARCHAR(500)    NULL,
    `duration`    INT             NOT NULL DEFAULT 0,
    `description` TEXT            NULL,
    `tags`        JSON            NULL,
    `status`      ENUM('pending','online','offline') NOT NULL DEFAULT 'pending',
    `created_at`  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_type_status` (`type`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='愈疗资源';

-- ===========================================================
-- 12. ResourcePlayLog 资源播放日志
-- ===========================================================
DROP TABLE IF EXISTS `resource_play_log`;
CREATE TABLE `resource_play_log` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`       BIGINT UNSIGNED NOT NULL,
    `resource_id`   BIGINT UNSIGNED NOT NULL,
    `play_duration` INT             NOT NULL DEFAULT 0,
    `completed`     BOOLEAN         NOT NULL DEFAULT FALSE,
    `created_at`    DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_user_time` (`user_id`, `created_at` DESC),
    KEY `idx_resource` (`resource_id`),
    CONSTRAINT `fk_play_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE,
    CONSTRAINT `fk_play_res` FOREIGN KEY (`resource_id`) REFERENCES `resource` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='资源播放日志';

-- ===========================================================
-- 13. DataExportLog 数据导出日志
-- ===========================================================
DROP TABLE IF EXISTS `data_export_log`;
CREATE TABLE `data_export_log` (
    `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`          BIGINT UNSIGNED NOT NULL,
    `export_type`      VARCHAR(50)     NOT NULL,
    `time_range_start` DATETIME        NOT NULL,
    `time_range_end`   DATETIME        NOT NULL,
    `file_url`         VARCHAR(500)    NULL,
    `status`           VARCHAR(20)     NOT NULL DEFAULT 'pending',
    `created_at`       DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_user_time` (`user_id`, `created_at` DESC),
    CONSTRAINT `fk_export_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='数据导出日志';

-- ===========================================================
-- 14. AdminUser 管理员表
-- ===========================================================
DROP TABLE IF EXISTS `admin_user`;
CREATE TABLE `admin_user` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `username`      VARCHAR(20)     NOT NULL,
    `password_hash` VARCHAR(255)    NOT NULL,
    `role`          VARCHAR(20)     NOT NULL DEFAULT 'admin',
    `is_disabled`   BOOLEAN         NOT NULL DEFAULT FALSE,
    `last_login_at` DATETIME        NULL,
    `created_at`    DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_username` (`username`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='管理员';

-- ===========================================================
-- 15. AuditLog 审计日志表
-- ===========================================================
DROP TABLE IF EXISTS `audit_log`;
CREATE TABLE `audit_log` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `operator_id`   BIGINT UNSIGNED NOT NULL,
    `operator_type` ENUM('user','admin','system') NOT NULL,
    `action`        VARCHAR(50)     NOT NULL,
    `target_type`   VARCHAR(50)     NOT NULL,
    `target_id`     BIGINT UNSIGNED NULL,
    `detail`        JSON            NULL,
    `ip`            VARCHAR(45)     NULL,
    `created_at`    DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_operator_time` (`operator_id`, `created_at` DESC),
    KEY `idx_action_time` (`action`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='审计日志';

-- ===========================================================
-- 16. UserSession 用户会话/Refresh Token 表（V1.1 新增）
-- ===========================================================
DROP TABLE IF EXISTS `user_session`;
CREATE TABLE `user_session` (
    `id`                  BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`             BIGINT UNSIGNED NOT NULL,
    `refresh_token_hash`  VARCHAR(255)    NOT NULL                COMMENT 'refresh token SHA-256 哈希',
    `user_agent`          VARCHAR(255)    NULL,
    `ip`                  VARCHAR(45)     NULL,
    `expires_at`          DATETIME        NOT NULL                COMMENT 'refresh token 过期时间（签发 + 30 天）',
    `revoked_at`          DATETIME        NULL                    COMMENT '主动撤销时间（NULL=有效）',
    `created_at`          DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_refresh_token_hash` (`refresh_token_hash`),
    KEY `idx_user_active` (`user_id`, `revoked_at`, `expires_at`),
    KEY `idx_expires` (`expires_at`),
    CONSTRAINT `fk_session_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户会话/Refresh Token';

-- ===========================================================
-- 启动外键检查
-- ===========================================================
SET FOREIGN_KEY_CHECKS = 1;