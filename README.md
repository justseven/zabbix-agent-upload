# Zabbix Agent 自动部署工具

这个工具可以自动部署Zabbix Agent到Linux和Windows服务器。

## 功能特点

- 支持Linux服务器通过SSH自动部署Zabbix Agent
- 可以指定IP范围进行批量部署
- 自动生成部署日志和结果文件

## 使用方法

### Linux服务器部署

```bash
python deploy_zabbix_agent.py -s <起始IP> -e <结束IP> -u <用户名> --password <密码>
```

## 依赖项

- Python 3.x
- paramiko (用于SSH连接)
- PsExec (用于Windows远程执行)

## 注意事项

- 部署前确保目标服务器网络可达
- 确保提供的凭据具有足够权限
- 执行代码前需修改install_zabbix_agent.sh文件中的Zabbix Server IP