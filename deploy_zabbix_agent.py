#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
Zabbix Agent自动部署脚本
功能: 直接处理指定范围内的IP地址，通过SSH登录服务器执行安装脚本
"""

import paramiko
import argparse
import logging
import sys
import os
import subprocess
import venv
import getpass
from datetime import datetime
from typing import List

# 设置日志
logging.basicConfig(level=logging.INFO, format='%(asctime)s - %(levelname)s - %(message)s')
logger = logging.getLogger(__name__)

# 全局变量存储结果
success_hosts = []
failed_hosts = []
ssh_failed_hosts = []


def setup_virtual_environment(venv_path: str) -> bool:
    """
    设置Python虚拟环境并安装依赖
    """
    try:
        # 创建虚拟环境
        logger.info(f"创建虚拟环境: {venv_path}")
        venv.create(venv_path, with_pip=True)
        
        # 根据操作系统确定激活脚本路径
        if os.name == 'nt':  # Windows
            pip_path = os.path.join(venv_path, 'Scripts', 'pip')
        else:  # Unix/Linux/macOS
            pip_path = os.path.join(venv_path, 'bin', 'pip')
        
        # 升级pip
        subprocess.run([pip_path, 'install', '--upgrade', 'pip'], check=True)
        
        # 安装依赖包
        subprocess.run([pip_path, 'install', 'paramiko'], check=True)
        
        logger.info("虚拟环境设置完成")
        return True
    except Exception as e:
        logger.error(f"虚拟环境设置失败: {e}")
        return False


def parse_args():
    """解析命令行参数"""
    parser = argparse.ArgumentParser(description='自动部署Zabbix Agent')
    parser.add_argument('-s', '--start-ip', required=True, help='起始IP地址')
    parser.add_argument('-e', '--end-ip', required=True, help='结束IP地址')
    parser.add_argument('-u', '--username', default='root', help='SSH用户名，默认为root')
    parser.add_argument('-p', '--port', type=int, default=22, help='SSH端口，默认为22')
    parser.add_argument('--password', help='SSH密码，如果不提供将提示输入')
    parser.add_argument('-v', '--venv', default='zabbix_venv', help='虚拟环境路径，默认为zabbix_venv')
    parser.add_argument('--setup-venv', action='store_true', help='设置虚拟环境')
    return parser.parse_args()


def ip_to_int(ip: str) -> int:
    """将IP地址转换为整数以便比较"""
    parts = ip.split('.')
    return int(parts[0]) * 256**3 + int(parts[1]) * 256**2 + int(parts[2]) * 256 + int(parts[3])


def int_to_ip(num: int) -> str:
    """将整数转换为IP地址"""
    return '.'.join([str((num >> (8 * i)) & 0xFF) for i in range(3, -1, -1)])


def generate_ip_range(start_ip: str, end_ip: str) -> List[str]:
    """生成指定范围内的所有IP地址"""
    start_num = ip_to_int(start_ip)
    end_num = ip_to_int(end_ip)
    
    if start_num > end_num:
        raise ValueError("起始IP不能大于结束IP")
    
    return [int_to_ip(num) for num in range(start_num, end_num + 1)]


def deploy_to_host(ip: str, username: str, password: str, port: int) -> bool:
    """
    通过SSH部署Zabbix Agent到指定主机
    返回: 是否成功
    """
    logger.info(f"正在处理IP: {ip}")
    
    ssh_client = paramiko.SSHClient()
    ssh_client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    
    try:
        # 建立SSH连接
        ssh_client.connect(hostname=ip, port=port, username=username, password=password, timeout=10)
        
        # 传输安装脚本
        sftp = ssh_client.open_sftp()
        sftp.put('install_zabbix_agent.sh', '/tmp/install_zabbix_agent.sh')
        sftp.chmod('/tmp/install_zabbix_agent.sh', 0o755)
        sftp.close()
        
        # 执行安装脚本
        logger.info(f"在 {ip} 上执行安装脚本...")
        stdin, stdout, stderr = ssh_client.exec_command(
            'sudo /tmp/install_zabbix_agent.sh', get_pty=True
        )
        
        # 获取执行结果
        output = stdout.read().decode('utf-8')
        error = stderr.read().decode('utf-8')
        exit_status = stdout.channel.recv_exit_status()
        
        # 记录输出
        if output:
            logger.debug(f"{ip} 标准输出:\n{output}")
        if error:
            logger.debug(f"{ip} 错误输出:\n{error}")
        
        # 清理远程文件
        ssh_client.exec_command('rm -f /tmp/install_zabbix_agent.sh')
        
        if exit_status == 0:
            logger.info(f"Zabbix Agent在 {ip} 上安装成功")
            success_hosts.append((ip, "安装成功"))
            return True
        else:
            logger.error(f"Zabbix Agent在 {ip} 上安装失败 (退出码: {exit_status})")
            failed_hosts.append((ip, f"安装失败(退出码: {exit_status})"))
            return False
            
    except paramiko.AuthenticationException:
        logger.error(f"SSH认证失败: {ip}")
        ssh_failed_hosts.append((ip, "SSH认证失败"))
        return False
    except paramiko.SSHException as e:
        logger.error(f"SSH连接错误 {ip}: {e}")
        ssh_failed_hosts.append((ip, f"SSH连接错误: {e}"))
        return False
    except Exception as e:
        logger.error(f"处理主机 {ip} 时发生错误: {e}")
        ssh_failed_hosts.append((ip, f"处理错误: {e}"))
        return False
    finally:
        ssh_client.close()


def print_results():
    """打印结果统计"""
    print("\n" + "="*50)
    print("           部署结果统计")
    print("="*50)
    print(f"总计处理: {len(success_hosts) + len(failed_hosts) + len(ssh_failed_hosts)} 台主机")
    print(f"\033[0;32m成功: {len(success_hosts)} 台主机\033[0m")
    print(f"\033[0;31m安装失败: {len(failed_hosts)} 台主机\033[0m")
    print(f"\033[0;31mSSH连接失败: {len(ssh_failed_hosts)} 台主机\033[0m")
    
    # 打印详细日志
    if success_hosts:
        print("\n\033[0;32m成功记录:\033[0m")
        print("\033[0;32mIP地址,状态\033[0m")
        for host in success_hosts:
            print(f"{host[0]},{host[1]}")
    
    if failed_hosts:
        print("\n\033[0;31m安装失败记录:\033[0m")
        print("\033[0;31mIP地址,状态\033[0m")
        for host in failed_hosts:
            print(f"{host[0]},{host[1]}")
    
    if ssh_failed_hosts:
        print("\n\033[0;31mSSH连接失败记录:\033[0m")
        print("\033[0;31mIP地址,状态\033[0m")
        for host in ssh_failed_hosts:
            print(f"{host[0]},{host[1]}")


def save_logs():
    """保存日志到文件"""
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    
    # 保存成功日志
    with open(f"success_{timestamp}.log", "w", encoding="utf-8") as f:
        f.write("IP地址,状态\n")
        for host in success_hosts:
            f.write(f"{host[0]},{host[1]}\n")
    
    # 保存失败日志
    with open(f"failed_{timestamp}.log", "w", encoding="utf-8") as f:
        f.write("IP地址,状态\n")
        for host in failed_hosts:
            f.write(f"{host[0]},{host[1]}\n")
    
    # 保存SSH连接失败日志
    with open(f"ssh_failed_{timestamp}.log", "w", encoding="utf-8") as f:
        f.write("IP地址,状态\n")
        for host in ssh_failed_hosts:
            f.write(f"{host[0]},{host[1]}\n")


def main():
    """主函数"""
    args = parse_args()
    
    # 如果需要设置虚拟环境
    if args.setup_venv:
        if setup_virtual_environment(args.venv):
            print("虚拟环境设置成功，请使用以下命令激活环境:")
            if os.name == 'nt':  # Windows
                print(f"{args.venv}\\Scripts\\activate")
            else:  # Unix/Linux/macOS
                print(f"source {args.venv}/bin/activate")
            return
        else:
            print("虚拟环境设置失败")
            return
    
    # 检查必要的文件
    if not os.path.exists('install_zabbix_agent.sh'):
        logger.error("未找到 install_zabbix_agent.sh 文件")
        return
    
    # 获取密码
    password = args.password
    if not password:
        password = getpass.getpass("请输入SSH密码: ")
    
    # 生成IP范围列表
    logger.info(f"生成从 {args.start_ip} 到 {args.end_ip} 的IP列表...")
    try:
        ip_list = generate_ip_range(args.start_ip, args.end_ip)
    except ValueError as e:
        logger.error(f"IP范围错误: {e}")
        return
    
    if not ip_list:
        logger.error("未生成有效的IP地址列表")
        return
    
    logger.info(f"共生成 {len(ip_list)} 个IP地址")
    
    # 处理每个IP
    processed_count = 0
    for ip in ip_list:
        processed_count += 1
        deploy_to_host(ip, args.username, password, args.port)
    
    # 输出结果
    print_results()
    save_logs()
    
    logger.info(f"部署完成，共处理 {processed_count} 台主机")


if __name__ == "__main__":
    main()