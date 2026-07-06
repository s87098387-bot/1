# Emotional Healing Assistant

项目名：基于AIGC的一个情绪愈疗助手  
小组号：9

## 项目简介

（占位，待 PRD 文档定稿后补充。一句话定位 + 目标用户 + 核心功能）

## 仓库结构

```
.
├── CLAUDE.md             # AI 协作规范（不纳入版本控制）
├── README.md             # 本文件
├── requirements.txt      # Python 依赖清单
├── db/                   # 数据库初始化与维护（详见 db/README.md）
│   ├── schema.sql        # MySQL 8.0+ DDL（16 张表）
│   ├── init_db.py        # 一键初始化脚本
│   └── README.md         # db/ 通用使用文档
├── prototype/            # 前端静态原型（HTML/CSS，浏览器直接打开预览）
└── docs/                 # 过程性文档（PRD / 调研 / 架构 / SRS / 前端规范，**不入库**）
```

## 快速开始

要求：**Python 3.9+**，**MySQL 8.0+**

### 1. 初始化数据库

```bash
# 1. 安装 Python 依赖
pip install -r requirements.txt

# 2. 设置 MySQL 密码为环境变量（按 shell 选其一）
#    bash / WSL / macOS:
export MYSQL_PASSWORD="你的密码"
#    Windows PowerShell:
$env:MYSQL_PASSWORD = "你的密码"
#    Windows CMD:
set MYSQL_PASSWORD=你的密码

# 3. 跑初始化脚本
python db/init_db.py
```

成功后 MySQL `emotion_db` 数据库会有 16 张空表 + 一条管理员账号 `admin / admin123`。完整说明、远程 MySQL、Docker 场景、故障排查见 [db/README.md](db/README.md)。

### 2. 启动后端

（占位，等 FastAPI 代码就绪后补充）

### 3. 启动前端

正式前端（Vue3）代码就绪前，`prototype/` 下提供一套**纯静态 HTML/CSS 原型**用于交互演示与评审，无需构建，浏览器直接打开 `prototype/index.html` 即可预览。

覆盖主要页面：登录/注册、MBTI 测试与结果、对话（GPT 风格布局 + 内嵌风险提示，含右下角演示控制台）、情绪档案、资源中心、个人中心、紧急联系人，以及若干管理端页面。设计规范与评审决策链见 `docs/frontend-spec/`。

## 文档与规范

- **AI 协作规范 / 环境说明 / 文档维护约定**：[CLAUDE.md](CLAUDE.md)
- **数据库初始化与维护**：[db/README.md](db/README.md)
- **架构设计 / PRD / 调研 / SRS**：在 `docs/` 目录下，**本地开发参考，不入库**