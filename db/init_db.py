"""
db/init_db.py
初始化 emotion_db：执行 db/schema.sql + 注入 admin 种子 + 自检。

用法（emotion 环境）：
    python db/init_db.py

凭据来源（优先级从高到低）：
    1. 环境变量 MYSQL_HOST / MYSQL_PORT / MYSQL_USER / MYSQL_PASSWORD / MYSQL_DB
    2. 下方常量（仅供本地一次性使用，**不要提交真实密码到 Git**）

⚠️ 重跑会清空 emotion_db 下所有表（schema.sql 含 DROP TABLE IF EXISTS）。
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import bcrypt
import pymysql

# Windows 控制台默认 GBK，强制 UTF-8 输出
if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
if sys.stderr.encoding and sys.stderr.encoding.lower() != "utf-8":
    sys.stderr.reconfigure(encoding="utf-8")

# ---------- 配置 ----------
MYSQL_HOST = os.environ.get("MYSQL_HOST", "localhost")
MYSQL_PORT = int(os.environ.get("MYSQL_PORT", "3306"))
MYSQL_USER = os.environ.get("MYSQL_USER", "root")
MYSQL_PASSWORD = os.environ.get("MYSQL_PASSWORD")
MYSQL_DB = os.environ.get("MYSQL_DB", "emotion_db")

ADMIN_USERNAME = "admin"
ADMIN_PASSWORD = "admin123"
ADMIN_ROLE = "super_admin"
BCRYPT_ROUNDS = 12

EXPECTED_TABLE_COUNT = 16
EXPECTED_TABLES = [
    "user", "user_profile", "emergency_contact", "conversation", "message",
    "emotion_record", "risk_event", "email_artifact", "knowledge_document",
    "knowledge_chunk", "resource", "resource_play_log", "data_export_log",
    "admin_user", "audit_log", "user_session",
]

SCRIPT_DIR = Path(__file__).resolve().parent
SCHEMA_PATH = SCRIPT_DIR / "schema.sql"


# ---------- SQL 切分 ----------
def split_sql(sql_text: str) -> list[str]:
    """按 ; 切分语句，跳掉空行与纯注释行。"""
    statements: list[str] = []
    for raw in sql_text.split(";"):
        # 去掉行注释
        lines = []
        for line in raw.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("--"):
                continue
            lines.append(line)
        cleaned = "\n".join(lines).strip()
        if cleaned:
            statements.append(cleaned)
    return statements


def read_schema(path: Path) -> str:
    if not path.exists():
        raise FileNotFoundError(f"schema.sql 未找到：{path}")
    return path.read_text(encoding="utf-8")


# ---------- 主流程 ----------
def main() -> int:
    if not MYSQL_PASSWORD:
        print("❌ MYSQL_PASSWORD 环境变量未设置。请按 shell 类型任选其一设置后再执行：")
        print("   bash / WSL / macOS zsh : export MYSQL_PASSWORD='你的密码'")
        print("   Windows PowerShell     : $env:MYSQL_PASSWORD = '你的密码'")
        print("   Windows CMD            : set MYSQL_PASSWORD=你的密码")
        return 1

    print(f"[1/5] 连接 MySQL {MYSQL_HOST}:{MYSQL_PORT} user={MYSQL_USER}")
    try:
        conn = pymysql.connect(
            host=MYSQL_HOST,
            port=MYSQL_PORT,
            user=MYSQL_USER,
            password=MYSQL_PASSWORD,
            charset="utf8mb4",
            autocommit=True,
            connect_timeout=10,
        )
    except pymysql.MySQLError as e:
        print(f"❌ 连接失败：{e}")
        return 1

    try:
        with conn.cursor() as cur:
            # ---- 1. 建库 + USE ----
            print(f"[2/5] 确保数据库 `{MYSQL_DB}` 存在")
            cur.execute(
                f"CREATE DATABASE IF NOT EXISTS `{MYSQL_DB}` "
                "DEFAULT CHARACTER SET utf8mb4 DEFAULT COLLATE utf8mb4_unicode_ci"
            )
            cur.execute(f"USE `{MYSQL_DB}`")
            cur.execute("SET time_zone = '+08:00'")

            # ---- 2. 执行 schema.sql ----
            print(f"[3/5] 执行 DDL：{SCHEMA_PATH.name}")
            schema_sql = read_schema(SCHEMA_PATH)
            statements = split_sql(schema_sql)
            print(f"     共 {len(statements)} 条语句，逐条执行…")
            for i, stmt in enumerate(statements, 1):
                first_line = stmt.splitlines()[0][:60]
                try:
                    cur.execute(stmt)
                except pymysql.MySQLError as e:
                    print(f"❌ 第 {i} 条失败（{first_line!r}…）：{e}")
                    return 1
            print(f"     ✅ DDL 执行完成")

            # ---- 3. 注入 admin 种子 ----
            print(f"[4/5] 注入 admin 种子（bcrypt rounds={BCRYPT_ROUNDS}）")
            pwd_hash = bcrypt.hashpw(
                ADMIN_PASSWORD.encode("utf-8"),
                bcrypt.gensalt(rounds=BCRYPT_ROUNDS),
            ).decode("utf-8")
            cur.execute("DELETE FROM admin_user WHERE username = %s", (ADMIN_USERNAME,))
            cur.execute(
                "INSERT INTO admin_user (username, password_hash, role) VALUES (%s, %s, %s)",
                (ADMIN_USERNAME, pwd_hash, ADMIN_ROLE),
            )
            print(f"     ✅ admin/{ADMIN_PASSWORD} 已创建（hash 前 30 字符：{pwd_hash[:30]}…）")

            # ---- 4. 自检 ----
            print(f"[5/5] 自检")
            cur.execute(
                "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = %s",
                (MYSQL_DB,),
            )
            actual_count = cur.fetchone()[0]
            assert actual_count == EXPECTED_TABLE_COUNT, (
                f"表数量不符：期望 {EXPECTED_TABLE_COUNT}，实际 {actual_count}"
            )
            print(f"     ✅ 表数量 = {actual_count}")

            cur.execute(
                "SELECT table_name FROM information_schema.tables "
                "WHERE table_schema = %s ORDER BY table_name",
                (MYSQL_DB,),
            )
            actual_tables = [r[0] for r in cur.fetchall()]
            missing = set(EXPECTED_TABLES) - set(actual_tables)
            assert not missing, f"缺失表：{missing}"
            print(f"     ✅ 全部 16 张表已建：{', '.join(actual_tables)}")

            cur.execute(
                "SELECT id, username, role, LEFT(password_hash, 7) AS hash_prefix "
                "FROM admin_user WHERE username = %s",
                (ADMIN_USERNAME,),
            )
            row = cur.fetchone()
            assert row is not None, "admin_user 找不到 admin 行"
            admin_id, admin_name, admin_role, hash_prefix = row
            assert admin_name == ADMIN_USERNAME
            assert admin_role == ADMIN_ROLE
            assert hash_prefix.startswith("$2b$") or hash_prefix.startswith("$2a$"), (
                f"哈希格式不像 bcrypt：{hash_prefix}"
            )
            print(f"     ✅ admin_user 行：id={admin_id} username={admin_name} role={admin_role}")

            # 重新查一次哈希，跑 bcrypt 校验
            cur.execute(
                "SELECT password_hash FROM admin_user WHERE username = %s",
                (ADMIN_USERNAME,),
            )
            stored_hash = cur.fetchone()[0].encode("utf-8")
            assert bcrypt.checkpw(ADMIN_PASSWORD.encode("utf-8"), stored_hash), (
                "bcrypt.checkpw 校验失败"
            )
            print(f"     ✅ bcrypt.checkpw('{ADMIN_PASSWORD}') = True")

            # FK 校验：尝试给不存在的 user_id 插 profile，应报错
            try:
                cur.execute(
                    "INSERT INTO user_profile (user_id) VALUES (%s)",
                    (99999999,),
                )
                cur.execute("DELETE FROM user_profile WHERE user_id = %s", (99999999,))
                print("     ⚠️ FK 未生效：插入不存在的 user_id 没报错")
            except pymysql.MySQLError as e:
                errno = e.args[0] if e.args else None
                assert errno == 1452, f"期望 FK 错误 1452，实际 {errno}: {e}"
                print(f"     ✅ FK 约束生效（errno=1452）")

            # 时区复核
            cur.execute("SELECT @@session.time_zone, NOW()")
            tz, now_val = cur.fetchone()
            print(f"     ✅ 时区：{tz}，NOW() = {now_val}")

    finally:
        conn.close()

    print()
    print("=" * 60)
    print(f"✅ emotion_db 初始化完成（{EXPECTED_TABLE_COUNT} 张表 + 1 条 admin 种子）")
    print(f"   数据库：{MYSQL_DB} @ {MYSQL_HOST}:{MYSQL_PORT}")
    print(f"   管理员账号：{ADMIN_USERNAME} / {ADMIN_PASSWORD}")
    print("=" * 60)
    return 0


if __name__ == "__main__":
    sys.exit(main())