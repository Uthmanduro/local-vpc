# vpcctl - Virtual Private Cloud Management Tool

A CLI tool to create and manage Virtual Private Clouds (VPCs) using Linux network namespaces, bridges, and iptables. This project demonstrates how cloud VPCs work under the hood by implementing core networking concepts from scratch.

## 🎯 Overview

`vpcctl` allows you to create isolated virtual networks on a single Linux host, complete with:

- Multiple VPCs with custom CIDR blocks
- Public and private subnets
- Inter-subnet routing within VPCs
- NAT gateway for internet access
- VPC-level isolation
- VPC peering for controlled cross-VPC communication
- Firewall rules (Security Groups)
- Full lifecycle management (create, inspect, delete)

## 🏗️ Architecture

```
┌────────────────────────────────────────────────────────────────────┐
│                          Physical Host                             │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │                    VPC Layer (Logical)                       │  │
│  │                                                              │  │
│  │  VPC-1: 10.0.0.0/16              VPC-2: 172.16.0.0/16        │  │
│  │  ┌──────────────────┐            ┌──────────────────┐        │  │
│  │  │  br-vpc-1        │◄──peering──►  br-vpc-2        │        │  │
│  │  │  (10.0.0.1)      │            │  (172.16.0.1)    │        │  │
│  │  └─────┬────────────┘            └────────┬─────────┘        │  │
│  │        │                                  │                  │  │
│  │    ┌───┴───┐                          ┌───┴───┐              │  │
│  │    │subnet1│subnet2│                  │subnet1│              │  │
│  └────┴───────┴───────┴──────────────────┴───────┴──────────────┘  │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │                  Physical Network Layer                      │  │
│  │                                                              │  │
│  │  eth0 (Physical Interface) ──────► Internet                  │  │
│  └──────────────────────────────────────────────────────────────┘  │
└────────────────────────────────────────────────────────────────────┘
```

## 📋 Prerequisites

- Linux system (Ubuntu 20.04+ or similar)
- Root/sudo access
- Python 3.x
- Basic Linux networking tools: `ip`, `iptables`, `bridge`

## 🚀 Installation

1. Clone the repository:

```bash
git clone <your-repo-url>
cd vpcctl-project
```

2. Make the script executable:

```bash
chmod +x vpcctl.py
```

3. Ensure you have necessary permissions:

```bash
sudo -i
```

## 📖 Usage

### Create a VPC

```bash
sudo ./vpcctl.py create vpc1 10.0.0.0/16
```

Options:

- `--internet-interface`: Specify the host's internet interface (default: eth0)

### Add a Subnet

```bash
# Add public subnet (with internet access)
sudo ./vpcctl.py add-subnet vpc1 public-subnet 10.0.1.0/24 --type public

# Add private subnet (no internet access)
sudo ./vpcctl.py add-subnet vpc1 private-subnet 10.0.2.0/24 --type private
```

### List VPCs

```bash
sudo ./vpcctl.py list
```

### Show VPC Details

```bash
sudo ./vpcctl.py show vpc1
```

### Apply Firewall Rules

Create a policy file (e.g., `web-policy.json`):

```json
{
  "ingress": [
    { "port": 80, "protocol": "tcp", "action": "allow" },
    { "port": 443, "protocol": "tcp", "action": "allow" },
    { "port": 22, "protocol": "tcp", "action": "deny" }
  ]
}
```

Apply the policy:

```bash
sudo ./vpcctl.py apply-firewall vpc1 public-subnet web-policy.json
```

### Create VPC Peering

```bash
sudo ./vpcctl.py peer vpc1 vpc2
```

### Delete a VPC

```bash
sudo ./vpcctl.py delete vpc1
```

## 🧪 Testing & Validation

### Test 1: Communication Between Subnets in Same VPC

```bash
# Create VPC and subnets
sudo ./vpcctl.py create vpc1 10.0.0.0/16
sudo ./vpcctl.py add-subnet vpc1 subnet-a 10.0.1.0/24 --type public
sudo ./vpcctl.py add-subnet vpc1 subnet-b 10.0.2.0/24 --type private

# Test connectivity from subnet-a to subnet-b
sudo ip netns exec vpc1-subnet-a ping -c 3 10.0.2.2
```

**Expected Result**: Ping should succeed (0% packet loss)

### Test 2: Public Subnet Internet Access

```bash
# Test outbound internet from public subnet
sudo ip netns exec vpc1-subnet-a curl -I https://google.com

# Test outbound internet from private subnet
sudo ip netns exec vpc1-subnet-b curl -I https://google.com
```

**Expected Results**:

- Public subnet: Should receive HTTP response
- Private subnet: Should timeout (no internet access)

### Test 3: VPC Isolation

```bash
# Create second VPC
sudo ./vpcctl.py create vpc2 10.1.0.0/16
sudo ./vpcctl.py add-subnet vpc2 web-subnet 10.1.1.0/24 --type public

# Try to ping from vpc1 to vpc2
sudo ip netns exec vpc1-subnet-a ping -c 3 10.1.1.2
```

**Expected Result**: Ping should fail (100% packet loss) - VPCs are isolated

### Test 4: VPC Peering

```bash
# Establish peering
sudo ./vpcctl.py peer vpc1 vpc2

# Try ping again
sudo ip netns exec vpc1-subnet-a ping -c 3 10.1.1.2
```

**Expected Result**: Ping should now succeed (0% packet loss)

### Test 5: Firewall Rules

```bash
# Deploy a web server in the subnet
sudo ip netns exec vpc1-subnet-a python3 -m http.server 80 &

# Test access before applying rules
curl http://10.0.1.2

# Apply firewall rules
sudo ./vpcctl.py apply-firewall vpc1 subnet-a web-policy.json

# Test access after rules
curl http://10.0.1.2  # Should work (port 80 allowed)
```

**Expected Result**: HTTP access allowed based on policy rules

### Test 6: Complete Cleanup

```bash
# Delete all VPCs
sudo ./vpcctl.py delete vpc1
sudo ./vpcctl.py delete vpc2

# Verify cleanup
sudo ip netns list  # Should not show vpc1/vpc2 namespaces
sudo ip link show | grep br-vpc  # Should not show bridges
```

**Expected Result**: All resources cleanly removed

## 🔧 Quick Setup Script

Use the provided `setup.sh` for automated testing:

```bash
chmod +x setup.sh
sudo ./setup.sh
```

## 🧹 Cleanup

Use the cleanup script to remove all VPCs and resources:

```bash
chmod +x cleanup.sh
sudo ./cleanup.sh
```

## 📁 Project Structure

```
vpcctl-project/
├── vpcctl.py              # Main CLI tool
├── README.md              # This file
├── setup.sh               # Quick setup and demo script
├── cleanup.sh             # Cleanup script
├── policies/              # Example firewall policies
│   ├── web-policy.json
│   ├── ssh-policy.json
│   └── database-policy.json
├── tests/                 # Test scripts
│   └── test_vpc.sh
└── docs/                  # Additional documentation
    └── architecture.md
```

## 🎯 Features Implemented

- ✅ VPC creation with custom CIDR blocks
- ✅ Subnet management (public/private)
- ✅ Inter-subnet routing within VPCs
- ✅ NAT gateway for public subnets
- ✅ VPC-level isolation using iptables
- ✅ VPC peering with non-overlapping CIDRs
- ✅ JSON-based firewall policies
- ✅ State management and persistence
- ✅ Complete lifecycle management
- ✅ Clean resource cleanup
- ✅ Detailed logging

## 🐛 Troubleshooting

### Issue: Subnets can't communicate

**Solution**: Check bridge status and veth attachments

```bash
ip link show master br-vpc1
```

### Issue: No internet access from public subnet

**Solution**: Verify IP forwarding and NAT rules

```bash
cat /proc/sys/net/ipv4/ip_forward  # Should be 1
iptables -t nat -L -n -v
```

### Issue: DNS not resolving

**Solution**: Check namespace DNS configuration

```bash
sudo ip netns exec vpc1-subnet-a cat /etc/resolv.conf
```

### Issue: VPCs not isolated

**Solution**: Check iptables FORWARD chain

```bash
iptables -L FORWARD -n -v
```

## 📝 Technical Details

### Linux Primitives Used

- **Network Namespaces**: Isolated network environments for each subnet
- **Linux Bridges**: Virtual switches connecting subnets within VPCs
- **Veth Pairs**: Virtual ethernet cables connecting namespaces to bridges
- **Iptables**: Firewall rules for isolation, NAT, and security groups
- **IP Routing**: Route tables for traffic flow between subnets

### State Management

VPC configurations are stored in `/var/lib/vpcctl/` as JSON files containing:

- VPC name and CIDR block
- Bridge interface details
- Subnet configurations
- Peering connections
- Gateway information

## 🎓 Learning Resources

- [Linux Network Namespaces](https://man7.org/linux/man-pages/man8/ip-netns.8.html)
- [Iptables Tutorial](https://www.frozentux.net/iptables-tutorial/iptables-tutorial.html)
- [Linux Bridge Documentation](https://wiki.linuxfoundation.org/networking/bridge)
- [AWS VPC Concepts](https://docs.aws.amazon.com/vpc/)

## 🤝 Contributing

Contributions are welcome! Please feel free to submit issues or pull requests.

## 📄 License

This project is licensed under the MIT License - see the LICENSE file for details.

## 👤 Author

[Your Name]

- GitHub: [@uthmanduro]
- LinkedIn: [https://linkedin.com/in/uthmanduro]
- Blog: [https://medium.com/@udurosinlohun/building-your-own-vpc-a-deep-dive-into-cloud-networking-fundamentals-f219e59af9bd]

## 🙏 Acknowledgments

This project was built to demonstrate cloud networking fundamentals using only Linux primitives. Special thanks to the Linux networking community for excellent documentation.

---

**Note**: This is an educational tool designed for learning purposes. For production VPC deployments, use established cloud providers or container orchestration platforms.
