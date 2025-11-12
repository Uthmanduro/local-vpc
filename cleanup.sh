#!/bin/bash

# Complete cleanup script for VPCctl
# This script removes ALL VPC-related resources from the system

set -e

# Determine how to run vpcctl
if [ -x "./vpcctl" ]; then
    VPCCTL="./vpcctl"
elif [ -f "./vpcctl" ]; then
    VPCCTL="python3 ./vpcctl"
else
    echo "Warning: vpcctl not found in current directory"
    VPCCTL=""
fi

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${YELLOW}=========================================${NC}"
echo -e "${YELLOW}VPCctl Complete Cleanup Script${NC}"
echo -e "${YELLOW}=========================================${NC}"
echo ""

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Error: This script must be run as root (use sudo)${NC}"
    exit 1
fi

# Ask for confirmation
read -p "This will delete ALL VPCs and related resources. Continue? (yes/no): " confirm
if [ "$confirm" != "yes" ]; then
    echo "Cleanup cancelled."
    exit 0
fi

echo ""
echo -e "${GREEN}Starting cleanup...${NC}"
echo ""

# 1. Delete all VPCs using vpcctl
echo "Step 1: Deleting VPCs using vpcctl..."
if [ -d "/var/lib/vpcctl" ] && [ -n "$VPCCTL" ]; then
    for vpc_file in /var/lib/vpcctl/*.json; do
        if [ -f "$vpc_file" ]; then
            vpc_name=$(basename "$vpc_file" .json)
            echo "  Deleting VPC: $vpc_name"
            $VPCCTL delete "$vpc_name" 2>/dev/null || true
        fi
    done
    echo -e "${GREEN}✓ VPCs deleted${NC}"
else
    if [ ! -d "/var/lib/vpcctl" ]; then
        echo "  No VPC state directory found"
    else
        echo "  vpcctl not available, will manually clean resources"
    fi
fi
echo ""

# 2. Kill any processes running in namespaces
echo "Step 2: Killing processes in network namespaces..."
for ns in $(ip netns list 2>/dev/null | awk '{print $1}'); do
    echo "  Killing processes in namespace: $ns"
    # Get PIDs in this namespace
    pids=$(ip netns pids "$ns" 2>/dev/null || true)
    if [ -n "$pids" ]; then
        for pid in $pids; do
            kill -9 "$pid" 2>/dev/null || true
        done
    fi
done
echo -e "${GREEN}✓ Processes killed${NC}"
echo ""

# 3. Delete all network namespaces
echo "Step 3: Deleting network namespaces..."
for ns in $(ip netns list 2>/dev/null | awk '{print $1}'); do
    echo "  Deleting namespace: $ns"
    ip netns delete "$ns" 2>/dev/null || true
done
echo -e "${GREEN}✓ Network namespaces deleted${NC}"
echo ""

# 4. Delete all veth pairs
echo "Step 4: Deleting veth pairs..."
for veth in $(ip link show type veth 2>/dev/null | grep -E 'veth-|peer-' | awk -F: '{print $2}' | awk '{print $1}'); do
    echo "  Deleting veth: $veth"
    ip link delete "$veth" 2>/dev/null || true
done
echo -e "${GREEN}✓ veth pairs deleted${NC}"
echo ""

# 5. Delete all bridges
echo "Step 5: Deleting bridges..."
for bridge in $(ip link show type bridge 2>/dev/null | grep 'br-' | awk -F: '{print $2}' | awk '{print $1}'); do
    echo "  Deleting bridge: $bridge"
    ip link set "$bridge" down 2>/dev/null || true
    ip link delete "$bridge" 2>/dev/null || true
done
echo -e "${GREEN}✓ Bridges deleted${NC}"
echo ""

# 6. Clean up iptables rules
echo "Step 6: Cleaning iptables rules..."
echo "  Flushing NAT table..."
iptables -t nat -F 2>/dev/null || true
echo "  Flushing filter table..."
iptables -F 2>/dev/null || true
echo "  Deleting custom chains..."
iptables -X 2>/dev/null || true
iptables -t nat -X 2>/dev/null || true
echo -e "${GREEN}✓ iptables rules cleaned${NC}"
echo ""

# 7. Clean up routing tables
echo "Step 7: Cleaning up routes..."
# Remove routes to VPC CIDRs
for cidr in $(ip route | grep -E '10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|192\.168\.' | grep 'via' | awk '{print $1}'); do
    echo "  Removing route: $cidr"
    ip route del "$cidr" 2>/dev/null || true
done
echo -e "${GREEN}✓ Routes cleaned${NC}"
echo ""

# 8. Remove state directory
echo "Step 8: Removing state directory..."
if [ -d "/var/lib/vpcctl" ]; then
    rm -rf /var/lib/vpcctl
    echo -e "${GREEN}✓ State directory removed${NC}"
else
    echo "  No state directory found"
fi
echo ""

# 9. Verify cleanup
echo "Step 9: Verifying cleanup..."
echo ""

# Check for remaining namespaces
ns_count=$(ip netns list 2>/dev/null | wc -l)
if [ "$ns_count" -eq 0 ]; then
    echo -e "${GREEN}✓ No network namespaces remaining${NC}"
else
    echo -e "${YELLOW}⚠ Warning: $ns_count network namespaces still exist${NC}"
    ip netns list
fi

# Check for remaining bridges
bridge_count=$(ip link show type bridge 2>/dev/null | grep -c 'br-' || echo "0")
if [ "$bridge_count" -eq 0 ]; then
    echo -e "${GREEN}✓ No VPC bridges remaining${NC}"
else
    echo -e "${YELLOW}⚠ Warning: $bridge_count bridges still exist${NC}"
fi

# Check for remaining veth pairs
veth_count=$(ip link show type veth 2>/dev/null | grep -c 'veth' || echo "0")
if [ "$veth_count" -eq 0 ]; then
    echo -e "${GREEN}✓ No veth pairs remaining${NC}"
else
    echo -e "${YELLOW}⚠ Warning: $veth_count veth pairs still exist${NC}"
fi

echo ""
echo -e "${GREEN}=========================================${NC}"
echo -e "${GREEN}Cleanup complete!${NC}"
echo -e "${GREEN}=========================================${NC}"
echo ""
echo "Summary:"
echo "  - VPCs deleted via vpcctl"
echo "  - Network namespaces removed"
echo "  - veth pairs deleted"
echo "  - Bridges removed"
echo "  - iptables rules flushed"
echo "  - Routing tables cleaned"
echo "  - State directory removed"
echo ""
echo "Your system is now clean of all VPCctl resources."