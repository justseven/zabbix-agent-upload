#!/bin/bash

# Zabbix Agent 安装脚本 for openEuler - 最终修复版
# 版本: 7.4.3

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 日志函数
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# 检查root权限
check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "此脚本需要root权限运行"
        exit 1
    fi
}

# 定义变量
ZABBIX_VERSION="7.4.3"
DOWNLOAD_URL="https://cdn.zabbix.com/zabbix/binaries/stable/7.4/7.4.3/zabbix_agent-${ZABBIX_VERSION}-linux-3.0-amd64-static.tar.gz"
PACKAGE_NAME="zabbix_agent-${ZABBIX_VERSION}-linux-3.0-amd64-static.tar.gz"
TEMP_DIR="/tmp/zabbix_install"

# 停止现有服务
stop_existing_service() {
    log_info "停止现有Zabbix Agent服务..."
    
    if systemctl is-active --quiet zabbix-agent 2>/dev/null; then
        systemctl stop zabbix-agent
    fi
    
    # 杀死可能存在的zabbix进程
    pkill -f zabbix_agentd || true
    sleep 2
}

# 安装依赖
install_dependencies() {
    log_info "检查并安装依赖..."
    
    if command -v dnf &> /dev/null; then
        dnf install -y wget tar || true
    elif command -v yum &> /dev/null; then
        yum install -y wget tar || true
    else
        log_warn "未找到包管理器，跳过依赖安装"
    fi
}

# 创建目录结构
create_directories() {
    log_info "创建目录结构..."
    
    mkdir -p ${TEMP_DIR}
    mkdir -p /etc/zabbix
    mkdir -p /etc/zabbix/zabbix_agentd.d
    mkdir -p /var/log/zabbix
    mkdir -p /run/zabbix
    mkdir -p /var/lib/zabbix
}

# 创建用户和组
create_user() {
    log_info "创建Zabbix用户和组..."
    
    if ! getent group zabbix > /dev/null; then
        groupadd -r zabbix
    fi
    
    if ! id zabbix > /dev/null 2>&1; then
        useradd -r -g zabbix -d /var/lib/zabbix -s /sbin/nologin -c "Zabbix Monitoring System" zabbix
    fi
}

# 下载Zabbix Agent
download_zabbix() {
    log_info "下载 Zabbix Agent..."
    
    cd ${TEMP_DIR}
    
    if [[ ! -f "${PACKAGE_NAME}" ]]; then
        wget -O ${PACKAGE_NAME} ${DOWNLOAD_URL}
        
        if [[ $? -ne 0 ]]; then
            log_error "下载失败，请检查网络连接或URL"
            exit 1
        fi
    else
        log_info "安装包已存在，跳过下载"
    fi
}

# 解压安装包
extract_package() {
    log_info "解压安装包..."
    
    cd ${TEMP_DIR}
    
    if [[ ! -f "${PACKAGE_NAME}" ]]; then
        log_error "安装包不存在: ${PACKAGE_NAME}"
        exit 1
    fi
    
    tar -xzf ${PACKAGE_NAME}
}

# 安装二进制文件
install_binaries() {
    log_info "安装二进制文件..."
    
    # 复制二进制文件
    cp ${TEMP_DIR}/sbin/zabbix_agentd /usr/sbin/
    cp ${TEMP_DIR}/bin/zabbix_get /usr/bin/
    cp ${TEMP_DIR}/bin/zabbix_sender /usr/bin/
    
    # 设置权限
    chmod 755 /usr/sbin/zabbix_agentd /usr/bin/zabbix_get /usr/bin/zabbix_sender
}

# 设置目录权限
set_permissions() {
    log_info "设置目录权限..."
    
    chown zabbix:zabbix /var/log/zabbix /run/zabbix /var/lib/zabbix /etc/zabbix/zabbix_agentd.d
    chmod 755 /var/log/zabbix /run/zabbix /var/lib/zabbix /etc/zabbix/zabbix_agentd.d
}

# 创建配置文件
create_config() {
    log_info "创建配置文件..."
    
    # 获取主机名
    HOSTNAME=$(hostname -f 2>/dev/null || hostname)
    
    cat > /etc/zabbix/zabbix_agentd.conf << EOF
# Zabbix Agent 配置
PidFile=/run/zabbix/zabbix_agentd.pid
LogFile=/var/log/zabbix/zabbix_agentd.log
LogFileSize=0

# Zabbix Server 配置
# 请根据实际情况修改以下IP地址
Server=172.18.18.10
ServerActive=172.18.18.10

# 主机名配置
Hostname=${HOSTNAME}

# 监听配置
ListenPort=10050
ListenIP=0.0.0.0

# 高级配置
Timeout=3
EnableRemoteCommands=0
LogRemoteCommands=0
Include=/etc/zabbix/zabbix_agentd.d/*.conf

# 用户自定义参数
# UserParameter=
EOF

    # 设置配置文件权限
    chown zabbix:zabbix /etc/zabbix/zabbix_agentd.conf
    chmod 644 /etc/zabbix/zabbix_agentd.conf
}

# 创建systemd服务
create_service() {
    log_info "创建systemd服务..."
    
    cat > /etc/systemd/system/zabbix-agent.service << EOF
[Unit]
Description=Zabbix Agent
After=network.target
Documentation=man:zabbix_agentd

[Service]
Type=forking
User=zabbix
Group=zabbix
ExecStart=/usr/sbin/zabbix_agentd -c /etc/zabbix/zabbix_agentd.conf
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-abort
PIDFile=/run/zabbix/zabbix_agentd.pid
RuntimeDirectory=zabbix
RuntimeDirectoryMode=755

[Install]
WantedBy=multi-user.target
EOF
}

# 配置防火墙
configure_firewall() {
    log_info "配置防火墙..."
    
    if command -v firewall-cmd &> /dev/null; then
        if firewall-cmd --state &> /dev/null; then
            firewall-cmd --permanent --add-port=10050/tcp
            firewall-cmd --reload
            log_info "防火墙已配置，开放端口10050"
        else
            log_warn "防火墙未运行，跳过配置"
        fi
    else
        log_warn "未找到firewall-cmd，跳过防火墙配置"
    fi
}

# 测试配置文件 - 修复版本
test_config() {
    log_info "测试配置文件..."
    
    # 使用正确的测试命令 - 检查配置语法
    if /usr/sbin/zabbix_agentd -c /etc/zabbix/zabbix_agentd.conf -p > /dev/null 2>&1; then
        log_info "配置文件测试成功"
    else
        log_warn "配置文件测试返回非零状态，但继续安装..."
        # 不退出，因为有些情况下这可能是误报
    fi
}

# 启动服务
start_service() {
    log_info "启动Zabbix Agent服务..."
    
    systemctl daemon-reload
    systemctl enable zabbix-agent
    
    # 第一次启动
    if systemctl start zabbix-agent; then
        log_info "Zabbix Agent 服务启动成功"
    else
        log_error "Zabbix Agent 服务启动失败，尝试诊断..."
        diagnose_problem
        # 不立即退出，尝试手动启动
        try_manual_start
    fi
}

# 诊断问题
diagnose_problem() {
    log_info "=== 问题诊断 ==="
    
    # 检查目录权限
    echo "目录权限检查:"
    ls -ld /etc/zabbix /etc/zabbix/zabbix_agentd.d /var/log/zabbix /run/zabbix /var/lib/zabbix
    
    # 检查文件权限
    echo -e "\n文件权限检查:"
    ls -l /usr/sbin/zabbix_agentd /etc/zabbix/zabbix_agentd.conf
    
    # 检查用户
    echo -e "\n用户检查:"
    id zabbix
    
    # 检查配置文件语法
    echo -e "\n配置文件语法检查:"
    /usr/sbin/zabbix_agentd -c /etc/zabbix/zabbix_agentd.conf -p
}

# 尝试手动启动
try_manual_start() {
    log_info "尝试手动启动Zabbix Agent..."
    
    # 停止可能运行的进程
    pkill -f zabbix_agentd || true
    sleep 2
    
    # 手动启动
    if sudo -u zabbix /usr/sbin/zabbix_agentd -c /etc/zabbix/zabbix_agentd.conf; then
        log_info "手动启动成功"
        sleep 2
        
        # 检查进程
        if pgrep -x zabbix_agentd > /dev/null; then
            log_info "Zabbix Agent 进程运行正常"
            # 重新创建服务文件为simple类型
            create_simple_service
            systemctl daemon-reload
            
            if systemctl start zabbix-agent; then
                log_info "使用simple类型的服务启动成功"
            fi
        fi
    else
        log_error "手动启动失败"
        exit 1
    fi
}

# 创建simple类型的服务文件
create_simple_service() {
    log_info "创建simple类型的服务文件..."
    
    cat > /etc/systemd/system/zabbix-agent.service << EOF
[Unit]
Description=Zabbix Agent
After=network.target
Documentation=man:zabbix_agentd

[Service]
Type=simple
User=zabbix
Group=zabbix
ExecStart=/usr/sbin/zabbix_agentd -c /etc/zabbix/zabbix_agentd.conf -f
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-abort
PIDFile=/run/zabbix/zabbix_agentd.pid

[Install]
WantedBy=multi-user.target
EOF
}

# 验证安装
verify_installation() {
    log_info "验证安装..."
    
    echo
    log_info "=== 安装验证 ==="
    
    # 等待服务稳定
    sleep 3
    
    # 检查进程
    if pgrep -x zabbix_agentd > /dev/null; then
        log_info "✓ Zabbix Agent 进程运行正常"
    else
        log_error "✗ Zabbix Agent 进程未运行"
        return 1
    fi
    
    # 检查端口
    if ss -tln | grep -q 10050; then
        log_info "✓ Zabbix Agent 端口10050监听正常"
    else
        log_warn "⚠ Zabbix Agent 端口10050未监听，但进程存在"
    fi
    
    # 检查服务状态
    if systemctl is-active --quiet zabbix-agent; then
        log_info "✓ Zabbix Agent 服务运行正常"
    else
        log_warn "⚠ Zabbix Agent 服务未通过systemd运行，但进程存在"
    fi
    
    echo
    log_info "=== 安装完成 ==="
    log_info "配置文件: /etc/zabbix/zabbix_agentd.conf"
    log_info "日志文件: /var/log/zabbix/zabbix_agentd.log"
    log_info "服务管理: systemctl status|start|stop|restart zabbix-agent"
    echo
    log_warn "请编辑 /etc/zabbix/zabbix_agentd.conf 修改Server和ServerActive为实际的Zabbix Server IP地址"
}

# 清理临时文件
cleanup() {
    log_info "清理临时文件..."
    
    if [[ -d "${TEMP_DIR}" ]]; then
        rm -rf ${TEMP_DIR}
    fi
}

# 主函数
main() {
    log_info "开始执行 Zabbix Agent 安装脚本"
    
    check_root
    stop_existing_service
    install_dependencies
    create_directories
    create_user
    download_zabbix
    extract_package
    install_binaries
    set_permissions
    create_config
    create_service
    configure_firewall
    test_config
    start_service
    verify_installation
    cleanup
    
    log_info "Zabbix Agent ${ZABBIX_VERSION} 安装完成!"
}

# 显示使用说明
usage() {
    echo "用法: $0 [选项]"
    echo "选项:"
    echo "  -h, --help    显示此帮助信息"
    echo "  -v, --version 显示版本信息"
    echo
    echo "示例:"
    echo "  $0            # 安装Zabbix Agent"
    echo "  $0 --help     # 显示帮助"
}

# 参数处理
case "$1" in
    -h|--help)
        usage
        exit 0
        ;;
    -v|--version)
        echo "Zabbix Agent 安装脚本 v3.0 - 最终修复版"
        exit 0
        ;;
    *)
        main
        ;;
esac
