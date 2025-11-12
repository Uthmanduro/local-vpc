.PHONY: install test clean setup help demo

# Determine how to run vpcctl
VPCCTL := $(shell if [ -x ./vpcctl ]; then echo "./vpcctl"; else echo "python3 ./vpcctl"; fi)

help:
	@echo "VPCctl - Virtual Private Cloud Management Tool"
	@echo ""
	@echo "Available targets:"
	@echo "  make setup      - Install dependencies and setup environment"
	@echo "  make install    - Install vpcctl to /usr/local/bin"
	@echo "  make test       - Run test suite"
	@echo "  make demo       - Run a quick demo"
	@echo "  make clean      - Clean up all VPCs and resources"
	@echo "  make uninstall  - Remove vpcctl from system"
	@echo ""

setup:
	@echo "Setting up VPCctl..."
	@chmod +x test-vpc.sh cleanup.sh 2>/dev/null || true
	@sudo mkdir -p /var/lib/vpcctl
	@echo "Checking dependencies..."
	@which python3 > /dev/null || (echo "Python3 not found. Please install it." && exit 1)
	@which ip > /dev/null || (echo "iproute2 not found. Please install it." && exit 1)
	@which iptables > /dev/null || (echo "iptables not found. Please install it." && exit 1)
	@echo "✓ All dependencies satisfied"
	@echo "✓ Setup complete"
	@echo ""
	@echo "You can now run vpcctl with either:"
	@echo "  sudo python3 ./vpcctl --help"
	@echo "  sudo ./vpcctl --help  (if executable)"

install: setup
	@echo "Installing vpcctl to /usr/local/bin..."
	@echo '#!/usr/bin/env python3' > /tmp/vpcctl-install
	@tail -n +2 vpcctl >> /tmp/vpcctl-install
	@cp /tmp/vpcctl-install /usr/local/bin/vpcctl
	@chmod +x /usr/local/bin/vpcctl
	@rm /tmp/vpcctl-install
	@echo "✓ vpcctl installed successfully"
	@echo "You can now run: sudo vpcctl --help"

uninstall:
	@echo "Removing vpcctl..."
	@rm -f /usr/local/bin/vpcctl
	@echo "✓ vpcctl uninstalled"

test: setup
	@echo "Running test suite..."
	@sudo bash ./test-vpc.sh

demo: setup
	@echo "Running quick demo..."
	@echo ""
	@echo "1. Creating demo VPC..."
	@sudo python3 ./vpcctl.py create demo-vpc 192.168.100.0/24 || true
	@echo ""
	@echo "2. Adding public subnet..."
	@sudo python3 ./vpcctl.py add-subnet demo-vpc web 192.168.100.0/25 --type public || true
	@echo ""
	@echo "3. Adding private subnet..."
	@sudo python3 ./vpcctl.py add-subnet demo-vpc db 192.168.100.128/25 --type private || true
	@echo ""
	@echo "4. Showing VPC details..."
	@sudo python3 ./vpcctl.py show demo-vpc
	@echo ""
	@echo "5. Starting web server in public subnet..."
	@sudo ip netns exec demo-vpc-web python3 -m http.server 8888 > /dev/null 2>&1 &
	@sleep 2
	@echo "6. Testing connectivity..."
	@curl -s http://192.168.100.1:8888 > /dev/null && echo "✓ Web server is reachable!" || echo "✗ Could not reach web server"
	@echo ""
	@echo "Demo complete! Clean up with: sudo make clean"

clean:
# 	@echo "🧹 Cleaning up all VPCs..."
# 	@for vpc in $(find /var/lib/vpcctl -type f -name '*.json' -exec basename -s .json {} \; 2>/dev/null); do \
# 		echo "Deleting VPC: $$vpc"; \
# 		sudo -E python3 ./vpcctl.py delete "$$vpc" 2>/dev/null || true; \
# 	done
# 	@echo "🧼 Cleaning up remaining namespaces..."
# 	@sudo ip netns list 2>/dev/null | grep -E 'vpc-|demo-' || true | awk '{print $$1}' | xargs -r -n1 sudo ip netns delete 2>/dev/null || true
# 	@echo "🪝 Cleaning up bridges..."
# 	@sudo ip -o link show type bridge | awk -F': ' '/br-vpc-|br-demo-/ {print $$2}' | xargs -r -n1 sudo ip link delete 2>/dev/null || true
# 	@echo "🔌 Cleaning up veth interfaces..."
# 	@sudo ip -o link show | awk -F': ' '/veth-|veth-ns-/ {print $2}' | cut -d'@' -f1 | xargs -r -n1 sudo ip link delete
# 	@echo "🔥 Flushing iptables NAT rules..."
# 	@sudo iptables -t nat -F 2>/dev/null || true
# 	@echo "🗑️ Removing leftover VPC state files..."
# 	@sudo rm -f /var/lib/vpcctl/*.json 2>/dev/null || true
# 	@echo "✅ Cleanup complete!"
#	
	@echo "🧹 Cleaning up VPCctl resources only..."
	@echo "⚠️  This will ONLY remove resources created by vpcctl"
	
	# 1️⃣ Delete VPCs using the Python script
	@echo "🗑️ Deleting VPCs via vpcctl..."
	@for vpc_file in $$(find /var/lib/vpcctl -name "*.json" -type f 2>/dev/null); do \
		vpc_name=$$(basename "$$vpc_file" .json); \
		echo "  Deleting VPC: $$vpc_name"; \
		sudo python3 ./vpcctl.py delete "$$vpc_name" 2>/dev/null || echo "    (VPC $$vpc_name not found)"; \
	done
	
	# 2️⃣ Clean up vpcctl namespaces only
	@echo "🧼 Cleaning up vpcctl network namespaces..."
	@sudo ip netns list 2>/dev/null | awk '/^[a-z]+-vpc-[a-z]+$$/ {print $$1}' | while read ns; do \
		echo "  Deleting namespace: $$ns"; \
		sudo ip netns delete "$$ns" 2>/dev/null || true; \
	done
	
	# 3️⃣ Clean up vpcctl bridges only  
	@echo "🪝 Cleaning up vpcctl bridges..."
	@sudo ip -o link show type bridge 2>/dev/null | awk -F': ' '/^br-[a-z]+-vpc$$/ {print $$2}' | while read bridge; do \
		echo "  Deleting bridge: $$bridge"; \
		sudo ip link set "$$bridge" down 2>/dev/null || true; \
		sudo ip link delete "$$bridge" 2>/dev/null || true; \
	done
	
	# 4️⃣ Clean up vpcctl veth interfaces only
	@echo "🔌 Cleaning up vpcctl veth interfaces..."
	@sudo ip -o link show 2>/dev/null | awk -F': ' '$$2 ~ /^veth-[a-z]+-vpc-[a-z]+$$/ {print $$2}' | cut -d'@' -f1 | while read iface; do \
		echo "  Deleting interface: $$iface"; \
		sudo ip link delete "$$iface" 2>/dev/null || true; \
	done
	
	# 5️⃣ Remove VPC state files
	@echo "📁 Removing VPC state files..."
	@sudo rm -f /var/lib/vpcctl/*.json 2>/dev/null || true
	
	@echo "✅ vpcctl cleanup complete!"

list:
	@echo "Current VPCs:"
	@sudo python3 ./vpcctl.py list