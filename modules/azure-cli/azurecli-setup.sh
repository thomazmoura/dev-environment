echo "->> Installing Azure CLI from pip" 
pip install azure-cli

echo "->> Adding azure devops extensions"
# Pinned: 1.0.6+ refuses Azure DevOps Server (on-premises) URLs (Azure/azure-devops-cli-extension#1506)
/usr/local/bin/az extension add --name azure-devops --version 1.0.5 --upgrade

