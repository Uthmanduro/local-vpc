# VPCctl Architecture Documentation

## Overview

This document explains the architecture and implementation details of VPCctl, a Linux-based Virtual Private Cloud management system.

## High-Level Architecture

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

## Component Deep Dive

### 1. VPC Structure

Each VPC consists of:

```
VPC (e.g., "my-vpc")
├── Bridge Interface (br-my-vpc)
│   ├── IP Address: First IP in CIDR (Gateway)
│   ├── State: UP
│   └── Type: Linux Bridge
│
├── Subnets (Network Namespaces)
│   ├── Public Subnet
│   │   ├── Namespace: vpc-name-subnet-name
│   │   ├── veth pair: host-end ↔ namespace-end
│   │   ├── NAT: Enabled (MASQUERADE)
│   │   └── Internet Access: Yes
│   │
│   └── Private Subnet
│       ├── Namespace: vpc-name-subnet-name
│       ├── veth pair: host-end ↔ namespace-end
│       ├── NAT: Disabled
│       └── Internet Access: No
│
├── Routing Table
│   ├── Default route via bridge gateway
│   └── Inter-subnet routes (automatic)
│
└── State File (/var/lib/vpcctl/vpc-name.json)
    └── Contains all configuration
```

### 2. Network Namespace Anatomy

```
┌─────────────────────────────────────────────────┐
│  Network Namespace: my-vpc-public-subnet        │
│                                                 │
│  ┌─────────────────────────────────────────┐    │
│  │  Network Stack (Isolated)               │    │
│  │                                         │    │
│  │  - Interfaces:                          │    │
│  │    • lo (loopback)                      │    │
│  │    • veth-ns-subnet (10.0.1.1/24)       │    │
│  │                                         │    │
│  │  - Routing Table:                       │    │
│  │    • 10.0.1.0/24 dev veth-ns-subnet     │    │
│  │    • default via 10.0.0.1               │    │
│  │                                         │    │
│  │  - iptables:                            │    │
│  │    • INPUT chain (firewall rules)       │    │
│  │    • OUTPUT chain                       │    │
│  │    • FORWARD chain                      │    │
│  └─────────────────────────────────────────┘    │
│                                                 |
│  ┌─────────────────────────────────────────┐    │
│  │  Processes Running in Namespace         │    │
│  │  - Web Server (port 8080)               │    │
│  │  - Application Services                 │    │
│  └─────────────────────────────────────────┘    │
└─────────────────────────────────────────────────┘
         │
         │ veth pair
         │
         ▼
┌─────────────────────────────────────────────────┐
│  Host Bridge (br-my-vpc)                        │
└─────────────────────────────────────────────────┘
```

### 3. veth Pair Connection

```
Namespace Side          Host Side              Bridge
─────────────          ─────────              ──────

veth-ns-subnet   ◄────►   veth-host-xyz   ◄───►  br-my-vpc
(10.0.1.1/24)            (no IP, UP)            (10.0.0.1/16)

    │                        │                     │
    │                        │                     │
    └────────────────────────┴─────────────────────┘
         Single L2 connection (like a cable)
```

### 4. Traffic Flow

#### Case 1: Subnet A → Subnet B (Same VPC)

```
┌──────────────┐
│  Subnet A    │
│  (10.0.1.1)  │
└──────┬───────┘
       │ 1. Packet to 10.0.2.1
       │    src: 10.0.1.1
       │    dst: 10.0.2.1
       ▼
┌──────────────┐
│   veth pair  │
└──────┬───────┘
       │ 2. Forward to bridge
       ▼
┌──────────────┐
│    Bridge    │
│  (10.0.0.1)  │
│              │
│ 3. Lookup dst│
│    MAC addr  │
└──────┬───────┘
       │ 4. Forward to correct port
       ▼
┌──────────────┐
│   veth pair  │
└──────┬───────┘
       │ 5. Deliver packet
       ▼
┌──────────────┐
│  Subnet B    │
│  (10.0.2.1)  │
└──────────────┘
```

#### Case 2: Public Subnet → Internet

```
┌──────────────┐
│ Public Subnet│
│  (10.0.1.1)  │
└──────┬───────┘
       │ 1. Packet to 8.8.8.8
       │    src: 10.0.1.1
       │    dst: 8.8.8.8
       ▼
┌──────────────┐
│    Bridge    │
│  (10.0.0.1)  │
└──────┬───────┘
       │ 2. Routing decision
       │    (default route)
       ▼
┌──────────────┐
│   iptables   │
│   NAT table  │
│              │
│ 3. MASQUERADE│
│    src: 10.0.1.1 → host_ip
└──────┬───────┘
       │ 4. Modified packet
       │    src: host_ip
       │    dst: 8.8.8.8
       ▼
┌──────────────┐
│  eth0 (Host) │
│   Internet   │
└──────────────┘
```

#### Case 3: Private Subnet → Internet (Blocked)

```
┌──────────────┐
│Private Subnet│
│  (10.0.2.1)  │
└──────┬───────┘
       │ 1. Packet to 8.8.8.8
       │    src: 10.0.2.1
       │    dst: 8.8.8.8
       ▼
┌──────────────┐
│    Bridge    │
│  (10.0.0.1)  │
└──────┬───────┘
       │ 2. Routing decision
       │    (default route)
       ▼
┌──────────────┐
│   iptables   │
│              │
│ 3. NO NAT    │
│    rule for  │
│    this subnet│
└──────┬───────┘
       │ 4. Packet dropped
       │    (no route for
       │     private IP)
       ✗ BLOCKED
```

### 5. VPC Peering Architecture

```
VPC-1 (10.0.0.0/16)              VPC-2 (172.16.0.0/16)
┌─────────────────┐              ┌─────────────────┐
│                 │              │                 │
│  br-vpc-1       │              │  br-vpc-2       │
│  (10.0.0.1)     │              │  (172.16.0.1)   │
│        │        │              │        │        │
│        │        │  Peering     │        │        │
│   ┌────▼────┐   │              │   ┌────▼────┐   │
│   │peer-vpc1│◄──┼──veth pair───┼──►│peer-vpc2│   │
│   └─────────┘   │              │   └─────────┘   │
│                 │              │                 │
│   Subnets:      │              │   Subnets:      │
│   - 10.0.1.0/24 │              │   - 172.16.1.0/24│
│   - 10.0.2.0/24 │              │   - 172.16.2.0/24│
└─────────────────┘              └─────────────────┘
         │                                │
         │        Host Routing Table      │
         │                                │
         └────► 172.16.0.0/16 via 10.0.0.1
                10.0.0.0/16 via 172.16.0.1 ◄────┘
```

Peering Requirements:

1. Non-overlapping CIDR blocks
2. veth pair connecting bridges
3. Static routes for each VPC's CIDR
4. Both bridges UP

### 6. Firewall (Security Groups)

```
┌─────────────────────────────────────────────────┐
│  Namespace: my-vpc-public-subnet                │
│                                                 │
│  ┌──────────────────────────────────────────┐   │
│  │         iptables Chains                  │   │
│  │                                          │   │
│  │  INPUT Chain:                            │   │
│  │  ┌────────────────────────────────────┐  │   │
│  │  │ Rule 1: tcp/80  → ACCEPT           │  │   │
│  │  │ Rule 2: tcp/443 → ACCEPT           │  │   │
│  │  │ Rule 3: tcp/22  → DROP             │  │   │
│  │  │ Rule 4: (default policy)           │  │   │
│  │  └────────────────────────────────────┘  │   │
│  │                                          │   │
│  │  Packet Processing:                      │   │
│  │  1. Incoming packet on port 80           │   │
│  │     → Match Rule 1 → ACCEPT              │   │
│  │  2. Incoming packet on port 22           │   │
│  │     → Match Rule 3 → DROP                │   │
│  └──────────────────────────────────────────┘   │
└─────────────────────────────────────────────────┘
```

### 7. State Management

```
/var/lib/vpcctl/
├── my-vpc.json
│   {
│     "name": "my-vpc",
│     "cidr": "10.0.0.0/16",
│     "bridge": "br-my-vpc",
│     "gateway": "10.0.0.1",
│     "subnets": {
│       "public": {
│         "cidr": "10.0.1.0/24",
│         "type": "public",
│         "namespace": "my-vpc-public",
│         "veth_host": "veth-host-xxx",
│         "veth_ns": "veth-ns-public",
│         "ip": "10.0.1.1"
│       }
│     },
│     "peerings": [
│       {
│         "peer_vpc": "second-vpc",
│         "veth": "peer-my-vpc"
│       }
│     ]
│   }
│
└── second-vpc.json
    { ... }
```

## Implementation Details

### Bridge as VPC Router

The Linux bridge serves multiple purposes:

1. **Layer 2 Switch**: Forwards frames between interfaces
2. **Layer 3 Router**: Has an IP address (gateway)
3. **Isolation Boundary**: Separate bridge per VPC

### NAT Implementation

```bash
# Enable IP forwarding (required for routing)
sysctl -w net.ipv4.ip_forward=1

# MASQUERADE: Replace source IP with host IP
iptables -t nat -A POSTROUTING \
  -s 10.0.0.0/16 \          # Source: VPC CIDR
  -o eth0 \                  # Output: Internet interface
  -j MASQUERADE              # Action: NAT

# Allow forwarding from bridge to internet
iptables -A FORWARD \
  -i br-my-vpc \             # Input: Bridge
  -o eth0 \                  # Output: Internet
  -j ACCEPT                  # Action: Allow

# Allow return traffic
iptables -A FORWARD \
  -i eth0 \                  # Input: Internet
  -o br-my-vpc \             # Output: Bridge
  -m state --state RELATED,ESTABLISHED \
  -j ACCEPT                  # Action: Allow established connections
```

### Routing Table Structure

**Host Routing Table:**

```
Destination     Gateway         Iface
10.0.0.0/16     0.0.0.0         br-my-vpc
172.16.0.0/16   0.0.0.0         br-second-vpc
0.0.0.0/0       192.168.1.1     eth0
```

**Namespace Routing Table:**

```
Destination     Gateway         Iface
10.0.1.0/24     0.0.0.0         veth-ns-subnet
0.0.0.0/0       10.0.0.1        veth-ns-subnet
```

## Performance Considerations

### Scalability

| Resource         | Limit | Notes                 |
| ---------------- | ----- | --------------------- |
| VPCs             | ~1000 | Limited by bridges    |
| Subnets per VPC  | ~100  | Limited by namespaces |
| Rules per subnet | ~100  | iptables performance  |

### Optimizations

1. **Bridge Learning**: Linux bridges learn MAC addresses to optimize forwarding
2. **Connection Tracking**: iptables uses conntrack for stateful firewall
3. **Namespace Isolation**: CPU/memory overhead is minimal per namespace

## Security Model

### Isolation Layers

1. **Network Namespace**: Complete network stack isolation
2. **Bridge Separation**: VPCs cannot see each other's traffic
3. **iptables**: Per-subnet firewall rules
4. **No routing by default**: Explicit peering required

### Attack Surface

- Namespaces share kernel with host
- Bridge forwarding decisions in kernel space
- iptables rules protect against unauthorized access
- NAT hides internal IPs from internet

## Comparison with Cloud VPCs

| Feature           | vpcctl              | AWS VPC             |
| ----------------- | ------------------- | ------------------- |
| Network Isolation | Namespaces          | Hypervisor          |
| Routing           | Linux routes        | Virtual router      |
| NAT               | iptables MASQUERADE | NAT Gateway service |
| Firewall          | iptables            | Security Groups     |
| Peering           | veth + routes       | VPC Peering         |
| Scale             | Single host         | Multi-datacenter    |

## Troubleshooting Guide

### Debug Commands

```bash
# List all namespaces
ip netns list

# Show interfaces in namespace
ip netns exec my-vpc-subnet ip link show

# Check routes in namespace
ip netns exec my-vpc-subnet ip route

# View iptables rules
ip netns exec my-vpc-subnet iptables -L -v -n

# Check bridge connections
bridge link show

# Monitor traffic
tcpdump -i br-my-vpc -n

# Check NAT rules
iptables -t nat -L -v -n
```

### Common Issues

1. **No internet from public subnet**

   - Check: IP forwarding enabled?
   - Check: NAT rules present?
   - Check: Default route exists?

2. **Cannot ping between subnets**

   - Check: Both in same VPC?
   - Check: Bridge is UP?
   - Check: Routes correct?

3. **VPC deletion fails**
   - Check: Processes still running?
   - Manual: `ip netns delete namespace`

## Conclusion

This architecture provides a real, working VPC implementation that mirrors cloud provider designs. It demonstrates:

- Network virtualization techniques
- Isolation strategies
- Routing and NAT implementation
- Stateful packet filtering
- Multi-tenancy patterns

Perfect for understanding cloud networking at a deep level!
