#!/bin/bash

# VPCctl Installation Script
# This script handles complete setup in one command

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

echo -e "${GREEN}=========================================${NC}"
echo -e "${GREEN}VPCctl Installation Script${NC}"
echo -e "${GREEN}=========================================${NC}"
echo ""

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Please run with sudo: sudo bash install.sh${NC}"
    exit 1
fi

# Step 1: Check prerequisites
echo -e "${YELLOW}[1/5] Checking prerequisites...${NC}"
MISSING_DEPS=""

if ! command -v python3 &> /dev/null; then
    MISSING_DEPS="$MISSING_DEPS python3"
fi

if ! command -v ip &> /dev/null; then
    MISSING_DEPS="$MISSING_DEPS iproute2"
fi

if ! command -v iptables &> /dev/null; then
    MISSING_DEPS="$MISSING_DEPS iptables"
fi

if [ -n "$MISSING_DEPS" ]; then
    echo -e "${RED}Missing dependencies:$MISSING_DEPS${NC}"
    echo ""
    echo "Install them with:"
    echo "  Ubuntu/Debian: sudo apt-get install -y$MISSING_DEPS"
    echo "  RHEL/CentOS:   sudo yum install -y$MISSING_DEPS"
    exit 1
fi

echo -e "${GREEN}✓ All dependencies satisfied${NC}"
echo ""

# Step 2: Create state directory
echo -e "${YELLOW}[2/5] Creating state directory...${NC}"
mkdir -p /var/lib/vpcctl
chmod 755 /var/lib/vpcctl
echo -e "${GREEN}✓ Created /var/lib/vpcctl${NC}"
echo ""

# Step 3: Make scripts executable
echo -e "${YELLOW}[3/5] Making scripts executable...${NC}"
chmod +x vpcctl test-vpc.sh cleanup.sh 2>/dev/null || true
echo -e "${GREEN}✓ Scripts are executable${NC}"
echo ""

# Step 4: Test vpcctl
echo -e "${YELLOW}[4/5] Testing vpcctl...${NC}"
if python3 ./vpcctl --help > /dev/null 2>&1; then
    echo -e "${GREEN}✓ vpcctl works correctly${NC}"
else
    echo -e "${RED}✗ vpcctl test failed${NC}"
    exit 1
fi
echo ""

# Step 5: Optional system-wide installation
echo -e "${YELLOW}[5/5] System-wide installation...${NC}"
read -p "Install vpcctl system-wide to /usr/local/bin? (y/n): " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    # Create wrapper script
    cat > /usr/local/bin/vpcctl << 'EOF'
#!/bin/bash
# VPCctl wrapper script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VPCCTL_SOURCE="$(find /root /home -name vpcctl -type f 2>/dev/null | grep -E 'vpcctl/vpcctl$' | head -1)"

if [ -z "$VPCCTL_SOURCE" ]; then
    # Try local directory
    if [ -f "./vpcctl" ]; then
        VPCCTL_SOURCE="./vpcctl"
    else
        echo "Error: vpcctl source not found"
        exit 1
    fi
fi

python3 "$VPCCTL_SOURCE" "$@"
EOF
    chmod +x /usr/local/bin/vpcctl
    echo -e "${GREEN}✓ Installed to /usr/local/bin/vpcctl${NC}"
    echo ""
    echo -e "${GREEN}You can now use: sudo vpcctl <command>${NC}"
else
    echo ""
    echo -e "${YELLOW}Skipped system-wide installation${NC}"
    echo -e "${YELLOW}Use: sudo python3 ./vpcctl <command>${NC}"
fi
echo ""

# Step 6: Show usage
echo -e "${GREEN}=========================================${NC}"
echo -e "${GREEN}Installation Complete!${NC}"
echo -e "${GREEN}=========================================${NC}"
echo ""
echo "Quick Start:"
echo ""
echo "  # Create a VPC"
if [ -f /usr/local/bin/vpcctl ]; then
    echo "  sudo vpcctl create my-vpc 10.0.0.0/16"
    echo ""
    echo "  # Add subnets"
    echo "  sudo vpcctl add-subnet my-vpc web 10.0.1.0/24 --type public"
    echo "  sudo vpcctl add-subnet my-vpc db 10.0.2.0/24 --type private"
    echo ""
    echo "  # View VPC"
    echo "  sudo vpcctl show my-vpc"
else
    echo "  sudo python3 ./vpcctl create my-vpc 10.0.0.0/16"
    echo ""
    echo "  # Add subnets"
    echo "  sudo python3 ./vpcctl add-subnet my-vpc web 10.0.1.0/24 --type public"
    echo "  sudo python3 ./vpcctl add-subnet my-vpc db 10.0.2.0/24 --type private"
    echo ""
    echo "  # View VPC"
    echo "  sudo python3 ./vpcctl show my-vpc"
fi
echo ""
echo "Run Tests:"
echo "  sudo bash ./test-vpc.sh"
echo ""
echo "Run Demo:"
echo "  sudo make demo"
echo ""
echo "Documentation:"
echo "  README.md       - Complete guide"
echo "  QUICKSTART.md   - 5-minute tutorial"
echo "  ARCHITECTURE.md - Technical deep dive"
echo ""
echo -e "${GREEN}Happy VPC building! 🚀${NC}"