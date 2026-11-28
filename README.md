# Azure Relay Bridge RDP demo

This Terraform configuration creates a Windows Server VM in a private subnet
and an Azure Relay Hybrid Connection. A VM-side azbridge service forwards the
Relay connection to the VM's local RDP port; a laptop-side azbridge process
exposes it on `127.1.0.2:13389`.

Relay authentication is key-free: the VM uses a Terraform-created user-assigned
managed identity, and the laptop uses your Azure CLI login. Relay RBAC role
assignments are made manually, not managed by Terraform.

```mermaid
flowchart LR
    RDP["Windows RDP client"] -->|"Local TCP 13389"| Client["azbridge on Windows or WSL"]
    Client -->|"Outbound HTTPS / WebSocket"| Relay["Azure Relay<br/>Hybrid Connection"]

    subgraph VNet["Azure private VNet"]
        Bridge["azbridge service<br/>(Windows VM, no public IP)"] -->|"Local TCP 3389"| Target["Windows RDP<br/>(same VM)"]
        Bridge -->|"Outbound HTTPS / WebSocket"| NAT["NAT Gateway"]
    end
    NAT --> Relay
```

Both bridge connections are outbound; RDP traffic flows through the Relay in
both directions. The WSL option listens on `127.0.0.1:13389` instead.

The dashed arrows show the logical path from client to VM, not a separate
inbound connection to the VM. Return traffic uses the established path.

```mermaid
flowchart TB
    Relay["Azure Relay"] <--> Local["Windows or WSL azbridge"]
    Local <--> Client["Windows RDP client"]
    Relay <--> Remote["VM azbridge service"]
    Remote <--> RDP["Windows RDP on VM"]
    linkStyle 0,1 stroke:#e67e22,stroke-width:2px,stroke-dasharray:6 4,marker-end:none
    linkStyle 2,3 stroke:#e67e22,stroke-width:2px,stroke-dasharray:6 4,marker-start:none
```

The VM has **no public IP**. An NSG denies all inbound connections, including
from the VNet. A NAT Gateway and its public IP provide **outbound-only**
internet access for the VM, including HTTPS/WebSockets to Azure Relay and
downloads from GitHub. The Relay endpoint itself is public and requires
authorization; it is not a private endpoint. Only RDP is forwarded, not the
entire network.

This follows the [azbridge article](https://techcommunity.microsoft.com/blog/messagingonazureblog/bridging-connectivity-exploring-azure-relay-bridge-azbridge/4294267).
Azure Relay is supported by Microsoft; the open-source azbridge tool is not
covered by Azure product support.

## Prerequisites

- An Azure subscription with permission to create the resources, including
  user-assigned identities and VM extensions. Register `Microsoft.Relay`,
  `Microsoft.ManagedIdentity`, `Microsoft.Compute`, and `Microsoft.Network`
  resource providers if needed. You or an administrator also need permission
  to manually assign Azure roles.
- Terraform 1.7 or later and Azure authentication supported by the
  [AzureRM provider](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs#authenticating-to-azure).
  For interactive use, sign in with `az login`; no Azure CLI resource creation
  commands are needed. Supply the intended subscription ID explicitly.
- A Windows x64 laptop with PowerShell, an RDP client, and outbound HTTPS
  (including WebSockets) to Azure Relay. Alternatively, run the laptop bridge
  in an x64 WSL distribution and use the Windows RDP client. The VM also needs
  access to GitHub release downloads. Corporate proxies or policies may block
  these paths.
- A globally unique Relay namespace name and a region supporting Azure Relay,
  NAT Gateway, and the selected VM size.

The Windows walkthrough below uses the portable azbridge 0.16.1 x64 ZIP, not
an MSI. It is self-contained but consists of an executable **and its adjacent
files**, so keep the extracted directory together. The upstream binaries are
unsigned; the download instructions verify the published SHA-256 digest. The
laptop downloads are ignored by Git and are not included in the repository.
For other laptop platforms, use the matching portable archive from
[azbridge releases](https://github.com/Azure/azure-relay-bridge/releases/tag/v0.16.1)
and the [upstream installation instructions](https://github.com/Azure/azure-relay-bridge/blob/v0.16.1/INSTALLATION.md).
Some platforms may require configuring the `127.1.0.2` loopback alias.

## Deploy

From this directory:

1. Copy `terraform.tfvars.example` to `terraform.tfvars`, then set the
   subscription ID, unique Relay namespace name, and preferred region. The
   defaults also create `rg-azbridge-demo` and a `Standard_D2s_v5` VM; see
   `variables.tf` to override them.
2. Set a strong Windows administrator password without putting it in the tfvars
   file or command history. In PowerShell:

   ```powershell
   $password = Read-Host 'Windows administrator password' -AsSecureString
   $env:TF_VAR_admin_password = [System.Net.NetworkCredential]::new('', $password).Password
   Remove-Variable password
   ```

   Or in Bash (including WSL):

   ```bash
   read -r -s -p "Windows administrator password: " TF_VAR_admin_password
   echo
   export TF_VAR_admin_password
   ```

3. Initialize and create the Relay and identity before deploying the VM:

   ```shell
   terraform init
   terraform apply -target=azurerm_relay_hybrid_connection.rdp -target=azurerm_user_assigned_identity.bridge
   terraform output -raw relay_hybrid_connection_id
   terraform output -raw bridge_identity_principal_id
   ```

   This targeted apply is a one-time bootstrap to make the manual RBAC
   assignments possible. Terraform will warn that targeting can produce
   incomplete changes; follow it with the full apply below.

4. In the Azure portal, open the Hybrid Connection `rdp` under your Relay
   namespace, then **Access control (IAM)**. At this Hybrid Connection scope,
   manually add:

   | Role | Member |
   | --- | --- |
   | Azure Relay Listener | Managed identity `id-azbridge-demo` (the principal ID output above) |
   | Azure Relay Sender | The user you will sign in as with `az login` on the laptop |

   Use the Relay entity scope output above, not the whole subscription.
   These are Relay data-access roles; ordinary Contributor access alone is
   not enough. Allow up to five minutes for role assignments to propagate.
   Terraform intentionally contains no `azurerm_role_assignment` resources.

5. Finish deploying:

   ```shell
   terraform plan
   terraform apply
   ```

   The VM extension downloads and verifies the portable ZIP, enables RDP, and
   starts an automatic `azbridgesvc` Windows service using the user-assigned
   identity. Its service-specific environment sets `AZURE_CLIENT_ID` to select
   that identity and `AZURE_TOKEN_CREDENTIALS=prod` to exclude developer
   credentials. The config contains only the Relay endpoint and forwarding
   settings, with no SAS key. It may take several minutes. An extension
   failure causes the apply to fail; check the VM extension status and logs in
   the Azure portal. Running service status alone does not prove that the Relay
   listener is connected.

## Connect with azbridge on Windows

1. Download the matching portable release into this checkout, without
   registering a program or modifying PATH:

   ```powershell
   .\scripts\get-azbridge.ps1
   ```

2. Sign in to Azure CLI in the same Windows environment where you will run
   azbridge. Use the tenant containing the Relay and the user assigned
   **Azure Relay Sender** above. Save the key-free client configuration:

   ```powershell
   az login --tenant <tenant-id>
   $env:AZURE_TOKEN_CREDENTIALS = 'dev'
   $config = terraform output -raw client_config
   if ($LASTEXITCODE -ne 0) { throw 'Could not retrieve client configuration' }
   $path = Join-Path (Get-Location) 'client_config.yml'
   [IO.File]::WriteAllText($path, ($config -join "`n"), (New-Object Text.UTF8Encoding($false)))
   Remove-Variable config
   ```

3. Keep the local bridge running in a terminal:

   ```powershell
   & .\.tools\azbridge-win-x64\azbridge.exe -f .\client_config.yml
   ```

4. Open Remote Desktop Connection and connect to `127.1.0.2:13389`. Sign in as
   `vm-azbridge\demoadmin` (or use your configured administrator username) and
   the password supplied above. Expect an RDP certificate name warning because
   the connection uses a loopback address; verify the VM's certificate through
   a trusted channel before accepting it.

## Connect with azbridge in WSL

This alternative runs the Linux x64 bridge in WSL and Remote Desktop Connection
on Windows. Run the following in WSL from this directory, using the same
Terraform state and inputs as the deployment.

1. If `.tools/azbridge-linux-x64/azbridge` is not present, download the
   portable release and verify its checksum:

   ```bash
   mkdir -p .tools/azbridge-linux-x64 &&
   curl -fL -o .tools/azbridge-linux-x64.tar.gz \
     https://github.com/Azure/azure-relay-bridge/releases/download/v0.16.1/azbridge.0.16.1.linux-x64.tar.gz &&
   echo 'c9e5010b8eefa7cb59766c2dd169c104be5b32a0bb696ac854db55b57883fb3c  .tools/azbridge-linux-x64.tar.gz' | sha256sum -c &&
     tar -xzf .tools/azbridge-linux-x64.tar.gz -C .tools/azbridge-linux-x64 &&
     rm .tools/azbridge-linux-x64.tar.gz
   ```

2. Sign in with Azure CLI **inside WSL** using the user assigned Azure Relay
   Sender above (Windows' CLI login is not shared with the Linux process).
   Save the key-free client config under your WSL home directory and change
   its bind address to `127.0.0.1` for Windows-to-WSL localhost forwarding.

   ```bash
   az login --tenant <tenant-id>
   export AZURE_TOKEN_CREDENTIALS=dev
   umask 077
   install -m 600 /dev/null "$HOME/.azbridge-demo-client.yml"
   terraform output -raw client_config > "$HOME/.azbridge-demo-client.yml" &&
     sed -i 's/127\.1\.0\.2/127.0.0.1/' "$HOME/.azbridge-demo-client.yml"
   ```

3. Keep the bridge running in WSL:

   ```bash
   ./.tools/azbridge-linux-x64/azbridge -f "$HOME/.azbridge-demo-client.yml"
   ```

4. On Windows, connect Remote Desktop Connection to `127.0.0.1:13389` and
   sign in as described in the Windows instructions. WSL normally forwards
   localhost ports to Windows; this also works with mirrored networking.
   Check [WSL networking](https://learn.microsoft.com/en-us/windows/wsl/networking)
   and firewall settings if the port is unreachable. The RDP certificate
   warning and verification guidance above also apply.

If connection fails, confirm that the extension succeeded, the VM is running,
the laptop bridge is listening, and both sides can reach the Relay service over
outbound HTTPS/WebSockets. Check the manual Listener/Sender assignments and
allow time for propagation; restart the VM service using the portal's Run
Command (`Restart-Service azbridgesvc`) if needed. The VM service logs to Windows Event Log under
`azbridgesvc`; inspect it using the Azure portal's VM Run Command if RDP is
unavailable. The local process also reports errors in its terminal. The Windows
service is configured to start on boot; the laptop process runs only while its
terminal is open.

azbridge 0.16.1 uses `DefaultAzureCredential`, not a CLI-only credential.
`AZURE_TOKEN_CREDENTIALS=dev` restricts the laptop to developer credentials,
including Azure CLI, but a signed-in Visual Studio identity can take precedence.
If authentication uses the wrong account, check other developer logins in the
same environment; a clean WSL environment with only `az login` avoids that
ambiguity. Keep Azure CLI installed and available on PATH while running the
bridge. No SAS authentication fallback is configured.

## Secrets

Relay configs: access is authorized by Entra ID, but the
Terraform state and plan files still contain the Windows administrator password
and VM extension settings, **even when marked sensitive**. Protect access to
the working directory and use an encrypted, access-controlled remote state
backend when sharing or collaborating. Do not commit state, tfvars containing
secrets or the downloaded binaries. The VM's service configuration is restricted
to SYSTEM and administrators. Principals with VM administration or Run Command
access can act using the attached managed identity. Protect your local Azure CLI
token cache. Windows credentials and RDP's own security are still required.

## Cleanup

The VM, disk, NAT Gateway, public IP, and active Relay listener incur Azure
charges. When finished, run `terraform destroy` from the same directory with
the same inputs and credentials; then delete the local client configuration and
downloaded `.tools` directory, and any WSL client config at
`~/.azbridge-demo-client.yml`. Clear the password from the current shell with
`Remove-Item Env:TF_VAR_admin_password` in PowerShell or
`unset TF_VAR_admin_password` in Bash. Manually remove any remaining role
assignments you created; Terraform does not track them. If the identity or Relay
is recreated, repeat the role assignments for the new principal and scope.

### Destroying a stopped VM

Azure can reject extension deletion with HTTP 409 when the VM is stopped.
The AzureRM extension resource has no skip-delete option, and Terraform's
`ignore_changes` does not suppress deletion. Starting the VM before running
`terraform destroy` avoids this issue.

If you are deleting the entire demo and want to leave the VM stopped:

1. Run `terraform plan -destroy` and confirm that
   `azurerm_windows_virtual_machine.demo` is scheduled for deletion in the
   correct workspace and subscription.
2. Forget only the extension, then immediately destroy the demo:

   ```shell
   terraform state rm azurerm_virtual_machine_extension.bridge
   terraform destroy
   ```

Removing the state entry does not delete the Azure extension. Deleting its
parent VM deletes it, so verify that VM deletion completes successfully.
Do not use this workaround if you intend to retain the VM or delete only the
extension. Do not run a normal `terraform apply` between these commands: it
would attempt to recreate an extension that still exists. If you abandon the
destroy, import the extension back into state before applying.

Use a fresh destroy plan after changing state; an earlier saved plan is stale.
Protect any state backup created by `terraform state rm`, since it contains
secrets.
