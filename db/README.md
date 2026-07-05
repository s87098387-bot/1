# db/ — 数据库初始化与维护

本目录存放 MySQL 数据库的结构脚本与一键初始化工具，是 `docs/architecture/系统架构设计说明书.md §5.4` 的可执行版本。

## 文件清单

| 文件 | 用途 |
|---|---|
| `schema.sql` | MySQL 8.0+ 完整 DDL（16 张表 + 索引 + 外键 + 时区设置） |
| `init_db.py` | Python 一键脚本：连接 MySQL → 执行 DDL → 注入 admin 种子 → 5 项自检 |

## 前置条件

- **MySQL 8.0+** 已安装并启动，账号具备 `CREATE DATABASE` / `CREATE TABLE` / `DROP TABLE` / `INSERT` / `SELECT` 权限
- **Python 3.9+**（bcrypt 5.0.0 wheel 要求 CPython ≥ 3.9 ABI）
- 已安装依赖：`pip install -r ../requirements.txt`

## 配置方式（环境变量）

`init_db.py` 通过环境变量读取 MySQL 连接信息，**全部都有默认值**，密码除外。

| 变量 | 默认值 | 说明 |
|---|---|---|
| `MYSQL_HOST` | `localhost` | MySQL 主机名 / IP |
| `MYSQL_PORT` | `3306` | MySQL 端口 |
| `MYSQL_USER` | `root` | 用户名 |
| `MYSQL_PASSWORD` | **必填，无默认** | 密码（不设则脚本直接拒绝执行） |
| `MYSQL_DB` | `emotion_db` | 要创建/使用的数据库名 |

> 安全说明：脚本**不再内置任何密码默认值**。如果环境变量没设 `MYSQL_PASSWORD`，脚本直接退出并提示，避免凭据泄露进 Git。

## 使用场景

### 场景 1：本地首次初始化（最常见）

```bash
# 1. 安装 Python 依赖（推荐用虚拟环境）
pip install -r requirements.txt

# 2. 设置密码（按 shell 任选其一）
#    bash / WSL / macOS zsh:
export MYSQL_PASSWORD="你的密码"

#    Windows PowerShell:
$env:MYSQL_PASSWORD = "你的密码"

#    Windows CMD:
set MYSQL_PASSWORD=你的密码

# 3. 执行（项目根目录）
python db/init_db.py
```

成功后终端会输出：

```
✅ emotion_db 初始化完成（16 张表 + 1 条 admin 种子）
   数据库：emotion_db @ localhost:3306
   管理员账号：admin / admin123
```

### 场景 2：远程 MySQL（云服务器 / Docker 容器 / 同学电脑）

只需覆盖环境变量，无需改代码：

```bash
export MYSQL_HOST=192.168.1.100
export MYSQL_PORT=3306
export MYSQL_USER=emotion_app
export MYSQL_PASSWORD=xxx
export MYSQL_DB=emotion_db
python db/init_db.py
```

注意：
- MySQL 服务端 `time_zone` 建议与本机一致（推荐 `+08:00`），否则 `DATETIME` 取值会漂移
- 用户权限需要包含 `ALL PRIVILEGES ON emotion_db.*` 或 `CREATE / DROP / INSERT / SELECT / INDEX / ALTER / REFERENCES`

### 场景 3：Docker 内的 MySQL

```bash
# 先让 MySQL 容器跑起来（见未来 docker-compose）
# 假设容器名 db_emotion，端口映射 3307 -> 3306
export MYSQL_HOST=localhost
export MYSQL_PORT=3307
export MYSQL_USER=root
export MYSQL_PASSWORD=$(docker exec db_emotion printenv MYSQL_ROOT_PASSWORD)
python db/init_db.py
```

### 场景 4：重置数据库（清空所有表后重建）

`schema.sql` 头部所有 CREATE 前都有 `DROP TABLE IF EXISTS`，**直接重跑脚本即可清空 + 重建 + 重置 admin 种子**：

```bash
python db/init_db.py
```

⚠️ **会清空 `MYSQL_DB` 下的所有数据**。生产环境请改用 Alembic 迁移。

### 场景 5：自定义数据库名（多环境隔离）

```bash
export MYSQL_DB=emotion_db_dev
python db/init_db.py
# 或
export MYSQL_DB=emotion_db_test
python db/init_db.py
```

## 自检项

`init_db.py` 末尾会自动跑 5 项检查，**全部通过才返回退出码 0**：

| # | 检查项 | 期望 |
|---|---|---|
| 1 | `information_schema.tables` 计数 | = 16 |
| 2 | 16 张表名与预期一致 | user / user_profile / emergency_contact / conversation / message / emotion_record / risk_event / email_artifact / knowledge_document / knowledge_chunk / resource / resource_play_log / data_export_log / admin_user / audit_log / user_session |
| 3 | `admin_user` 存在 `admin / super_admin` 行 | 哈希以 `$2b$` 或 `$2a$` 开头 |
| 4 | `bcrypt.checkpw('admin123', stored_hash)` | True |
| 5 | FK 约束生效 | 插入不存在的 `user_id` 到 `user_profile` 触发 errno=1452 |

任一项失败 → 打印原因 + 退出码 1，方便 CI 集成。

## 故障排查

| 现象 | 原因 | 处理 |
|---|---|---|
| `Can't connect to MySQL server on 'localhost'` | MySQL 未启动 / 端口不通 / 防火墙 | `mysqladmin ping -h $MYSQL_HOST -P $MYSQL_PORT` 检查；确认 MySQL 服务状态 |
| `Access denied for user 'xxx'@'xxx'` | 用户名或密码错 | 检查 `MYSQL_USER` `MYSQL_PASSWORD`；MySQL 8.0 默认 `caching_sha2_password`，pymysql 1.2.0 已支持 |
| `Unknown database 'emotion_db'` | — | 脚本会先 `CREATE DATABASE IF NOT EXISTS`，若仍出现说明用户缺库级 CREATE 权限 |
| `ModuleNotFoundError: No module named 'pymysql'` | 依赖未装 | `pip install -r requirements.txt` |
| `ModuleNotFoundError: No module named 'bcrypt'` | 同上 | 同上 |
| Windows 控制台 emoji / 中文乱码 | GBK 编码 | 脚本已强制 UTF-8 输出；如仍乱码命令前加 `PYTHONIOENCODING=utf-8` |
| `MYSQL_PASSWORD environment variable is required` | 没设密码 | 见场景 1 步骤 2 |
| bcrypt 安装失败 | Python 版本过旧 | 升级到 Python 3.9+ |
| 想跑但 MySQL 不在 3306 | — | `export MYSQL_PORT=33306` 再跑 |

## 与架构文档的同步关系

`schema.sql` 与 `docs/architecture/系统架构设计说明书.md §5.4` **必须保持双向同步**：

- 架构文档变更 → 更新 `schema.sql` → 提交
- `schema.sql` 变更 → 反向同步架构文档 §5.4（DDL 章节的简表 + 完整 DDL 代码块）

后续引入 Alembic 后，`schema.sql` 仅作为"首次初始化基线"，日常演进以迁移文件（`db/migrations/versions/*.py`）为准。

## 安全注意

- **永远不要**把真实密码 commit 到 `init_db.py` 或任何文件
- 演示用默认管理员密码 `admin123` **仅供本地开发**；演示完请改
- 生产部署走环境变量 / 密钥管理服务（Vault / AWS Secrets Manager / Kubernetes Secret）
- 给数据库账号最小权限：应用账号只需要 `CRUD`，不需要 `DROP` / `GRANT`