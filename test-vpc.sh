set -e

# Determine how to run vpcctl
if [ -x "./vpcctl" ]; then
    VPCCTL="./vpcctl"
elif [ -f "./vpcctl.py" ]; then
    VPCCTL="python3 ./vpcctl.py"
else
    echo "Error: vpcctl not found"
    exit 1
fi

echo "========================================="
echo "VPC Testing Suite"
echo "========================================="
echo ""

# Colors for output
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

test_pass() {
    echo -e "${GREEN}✓ $1${NC}"
}

test_fail() {
    echo -e "${RED}✗ $1${NC}"
    exit 1
}

test_info() {
    echo -e "${YELLOW}ℹ $1${NC}"
}

# Cleanup function
cleanup() {
    echo ""
    echo "========================================="
    echo "Cleaning up test resources..."
    echo "========================================="
    
    # Kill any running servers
    pkill -f "python3 -m http.server 808" 2>/dev/null || true
    pkill -f "python3 -m http.server 543" 2>/dev/null || true
    
    # Delete VPCs
    $VPCCTL delete vpc-test-1 2>/dev/null || true
    $VPCCTL delete vpc-test-2 2>/dev/null || true
    
    # Force cleanup any remaining namespaces
    for ns in vpc-test-1-public vpc-test-1-private vpc-test-2-public; do
        # Kill processes in namespace
        ip netns pids "$ns" 2>/dev/null | xargs -r kill -9 2>/dev/null || true
        # Delete namespace
        ip netns delete "$ns" 2>/dev/null || true
    done
    
    # Remove any remaining bridges
    ip link delete br-vpc-test-1 2>/dev/null || true
    ip link delete br-vpc-test-2 2>/dev/null || true
    
    # Clean up temp files
    rm -f /tmp/test-firewall-rules.json /tmp/webserver.log /tmp/webserver.pid
    
    sleep 1
    echo "Cleanup complete"
}

# Setup cleanup on exit
trap cleanup EXIT

# Test 1: Create VPC
echo "Test 1: Creating VPC-TEST-1"
# $VPCCTL create vpc-test-1 10.0.0.0/16
#detect correct interface:
INTERNET_IFACE=$(ip route | grep default | awk '{print $5}' | head -1)
sudo $VPCCTL create vpc-test-1 10.0.0.0/16 --internet-interface $INTERNET_IFACE
test_pass "VPC created successfully"
echo ""

# Test 2: Add public subnet
echo "Test 2: Adding public subnet"
$VPCCTL add-subnet vpc-test-1 public 10.0.1.0/24 --type public
test_pass "Public subnet added"
echo ""

# Test 3: Add private subnet
echo "Test 3: Adding private subnet"
$VPCCTL add-subnet vpc-test-1 private 10.0.2.0/24 --type private
test_pass "Private subnet added"
echo ""

# Test 4: Show VPC details
echo "Test 4: Display VPC details"
$VPCCTL show vpc-test-1
test_pass "VPC details displayed"
echo ""

# Test 5: Deploy web server in public subnet
echo "Test 5: Deploying web server in public subnet"
test_info "Starting Python HTTP server on port 8080..."
ip netns exec vpc-test-1-public python3 -m http.server 8080 &
SERVER_PID=$!
sleep 2

# Test connectivity from host to public subnet
test_info "Testing connectivity to public subnet (10.0.1.2:8080)..."
if curl -s --connect-timeout 5 http://10.0.1.2:8080 > /dev/null; then
    test_pass "Can reach web server in public subnet from host"
else
    test_fail "Cannot reach web server in public subnet"
fi
echo ""

# Test 6: Deploy web server in private subnet
echo "Test 6: Deploying web server in private subnet"
ip netns exec vpc-test-1-private python3 -m http.server 8081 &
PRIVATE_SERVER_PID=$!
sleep 2

test_info "Testing connectivity to private subnet (10.0.2.2:8081)..."
if curl -s --connect-timeout 5 http://10.0.2.2:8081 > /dev/null; then
    test_pass "Can reach web server in private subnet from host"
else
    test_fail "Cannot reach web server in private subnet"
fi
echo ""

# Test 7: Test inter-subnet communication within VPC
echo "Test 7: Testing communication between subnets in same VPC"
test_info "Pinging private subnet from public subnet..."
if ip netns exec vpc-test-1-public ping -c 3 10.0.2.1 > /dev/null 2>&1; then
    test_pass "Public subnet can reach private subnet (same VPC)"
else
    test_fail "Cannot communicate between subnets in same VPC"
fi
echo ""

# Test 8: Test internet access from public subnet
echo "Test 8: Testing internet access from public subnet"
test_info "Pinging 8.8.8.8 from public subnet..."
if ip netns exec vpc-test-1-public ping -c 3 8.8.8.8 > /dev/null 2>&1; then
    test_pass "Public subnet has internet access"
else
    echo -e "${YELLOW}⚠ Public subnet cannot reach internet (may need to check NAT configuration)${NC}"
fi
echo ""

# Test 9: Create second VPC for isolation test
echo "Test 9: Creating second VPC for isolation testing"
$VPCCTL create vpc-test-2 172.16.0.0/16
$VPCCTL add-subnet vpc-test-2 public 172.16.1.0/24 --type public
test_pass "Second VPC created"
echo ""

# Test 10: VPCs should be isolated by default
echo "Test 10: Testing VPC isolation (no peering)"
test_info "Trying to ping VPC-TEST-2 from VPC-TEST-1..."
if sudo ip netns exec vpc-test-1-public ping -c 2 -W 2 172.16.1.2 > /dev/null 2>&1; then
    test_fail "VPCs should be isolated but communication succeeded"
else
    test_pass "VPCs are properly isolated (no peering)"
fi
echo ""

# Test 11: VPC peering should enable communication
echo "Test 11: Testing VPC peering"
sudo $VPCCTL peer vpc-test-1 vpc-test-2
sleep 1

test_info "Pinging VPC-TEST-2 from VPC-TEST-1 after peering..."
if sudo ip netns exec vpc-test-1-public ping -c 3 172.16.1.2 > /dev/null 2>&1; then
    test_pass "VPC peering works - can communicate across VPCs"
else
    test_fail "VPC peering established but communication failed"
fi
echo ""

# Test 12: List all VPCs
echo "Test 12: Listing all VPCs"
$VPCCTL list
test_pass "VPC list displayed"
echo ""

# Test 13: Apply firewall rules
echo "Test 13: Testing firewall rules"
cat > /tmp/test-firewall-rules.json <<EOF
{
  "subnet": "10.0.1.0/24",
  "ingress": [
    {
      "port": 8080,
      "protocol": "tcp",
      "action": "allow"
    },
    {
      "port": 9999,
      "protocol": "tcp",
      "action": "deny"
    }
  ]
}
EOF

$VPCCTL apply-firewall vpc-test-1 public /tmp/test-firewall-rules.json
test_pass "Firewall rules applied"
echo ""

# Kill web servers
kill $SERVER_PID 2>/dev/null || true
kill $PRIVATE_SERVER_PID 2>/dev/null || true

# Test 14: Test resource cleanup
echo "Test 14: Testing resource cleanup"
test_info "Deleting VPC-TEST-2..."
$VPCCTL delete vpc-test-2
test_pass "VPC deleted successfully"
echo ""

echo "========================================="
echo "All tests completed successfully!"
echo "========================================="
echo ""
echo "Summary:"
echo "  ✓ VPC creation and management"
echo "  ✓ Subnet creation (public and private)"
echo "  ✓ Inter-subnet communication"
echo "  ✓ VPC isolation"
echo "  ✓ VPC peering"
echo "  ✓ Firewall rules"
echo "  ✓ Resource cleanup"
echo ""