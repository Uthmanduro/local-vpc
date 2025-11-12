#!/usr/bin/env python3
"""
vpcctl - Virtual Private Cloud Management Tool
A CLI tool to create and manage VPCs using Linux network namespaces
"""

import argparse
import json
import subprocess
import sys
import os
from datetime import datetime
import ipaddress
from time import sleep

class Logger:
    """Simple logging utility"""
    @staticmethod
    def log(message, level="INFO"):
        timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        print(f"[{timestamp}] [{level}] {message}")
    
    @staticmethod
    def error(message):
        Logger.log(message, "ERROR")
    
    @staticmethod
    def success(message):
        Logger.log(message, "SUCCESS")
    
    @staticmethod
    def warning(message):
        Logger.log(message, "WARNING")

class VPCManager:
    """Main VPC management class"""
    
    def __init__(self):
        self.state_dir = "/var/lib/vpcctl"
        self.ensure_state_dir()
    
    def ensure_state_dir(self):
        """Create state directory if it doesn't exist"""
        if not os.path.exists(self.state_dir):
            os.makedirs(self.state_dir)
            Logger.log(f"Created state directory: {self.state_dir}")
    
    def run_cmd(self, cmd, check=True, capture=True):
        """Execute shell command"""
        Logger.log(f"Executing: {cmd}")
        try:
            if capture:
                result = subprocess.run(
                    cmd, shell=True, check=check,
                    capture_output=True, text=True
                )
                return result.stdout.strip()
            else:
                subprocess.run(cmd, shell=True, check=check)
                return None
        except subprocess.CalledProcessError as e:
            if check:
                Logger.error(f"Command failed: {cmd}")
                Logger.error(f"Error: {e.stderr}")
                raise
            return None
    
    def save_vpc_state(self, vpc_name, vpc_data):
        """Save VPC configuration to state file"""
        state_file = f"{self.state_dir}/{vpc_name}.json"
        with open(state_file, 'w') as f:
            json.dump(vpc_data, f, indent=2)
        Logger.log(f"Saved VPC state to {state_file}")
    
    def load_vpc_state(self, vpc_name):
        """Load VPC configuration from state file"""
        state_file = f"{self.state_dir}/{vpc_name}.json"
        if not os.path.exists(state_file):
            Logger.error(f"VPC {vpc_name} not found")
            return None
        with open(state_file, 'r') as f:
            return json.load(f)
    
    def delete_vpc_state(self, vpc_name):
        """Delete VPC state file"""
        state_file = f"{self.state_dir}/{vpc_name}.json"
        if os.path.exists(state_file):
            os.remove(state_file)
            Logger.log(f"Deleted VPC state file: {state_file}")
    
    def create_vpc(self, vpc_name, cidr_block, internet_interface="eth0"):
        """Create a new VPC"""
        Logger.log(f"Creating VPC: {vpc_name} with CIDR: {cidr_block}")
        
        # Check if VPC already exists
        if os.path.exists(f"{self.state_dir}/{vpc_name}.json"):
            Logger.error(f"VPC {vpc_name} already exists")
            return False
        
        # Validate CIDR
        try:
            network = ipaddress.ip_network(cidr_block)
        except ValueError as e:
            Logger.error(f"Invalid CIDR block: {e}")
            return False
        
        bridge_name = f"br-{vpc_name}"
        
        # Create bridge
        self.run_cmd(f"ip link add {bridge_name} type bridge")
        self.run_cmd(f"ip link set {bridge_name} up")
        
        # Assign gateway IP to bridge (first IP in CIDR)
        gateway_ip = str(list(network.hosts())[0])
        self.run_cmd(f"ip addr add {gateway_ip}/{network.prefixlen} dev {bridge_name}")
        
        # FIX: More specific isolation rules that don't block NAT traffic
        # Allow traffic to/from internet interface for NAT
        self.run_cmd(f"iptables -I FORWARD -i {bridge_name} -o {internet_interface} -j ACCEPT", check=False)
        self.run_cmd(f"iptables -I FORWARD -i {internet_interface} -o {bridge_name} -m state --state RELATED,ESTABLISHED -j ACCEPT", check=False)
        
        # Allow traffic within the same bridge
        self.run_cmd(f"iptables -I FORWARD -i {bridge_name} -o {bridge_name} -j ACCEPT", check=False)
        
        # Drop all other cross-bridge traffic (VPC isolation)
        self.run_cmd(f"iptables -A FORWARD -i {bridge_name} ! -o {bridge_name} -j DROP", check=False)
        self.run_cmd(f"iptables -A FORWARD -o {bridge_name} ! -i {bridge_name} -j DROP", check=False)

        Logger.success(f"Created bridge {bridge_name} with gateway {gateway_ip}")
        
        # Save VPC state
        vpc_data = {
            "name": vpc_name,
            "cidr": cidr_block,
            "bridge": bridge_name,
            "gateway": gateway_ip,
            "internet_interface": internet_interface,
            "subnets": {},
            "peerings": []
        }
        self.save_vpc_state(vpc_name, vpc_data)
        
        Logger.success(f"VPC {vpc_name} created successfully")
        return True
    

    def add_subnet(self, vpc_name, subnet_name, subnet_cidr, subnet_type="private"):
        """Add a subnet to a VPC"""
        Logger.log(f"Adding subnet {subnet_name} ({subnet_cidr}) to VPC {vpc_name}")
        
        vpc_data = self.load_vpc_state(vpc_name)
        if not vpc_data:
            return False
        
        # Check if subnet already exists
        if subnet_name in vpc_data["subnets"]:
            Logger.error(f"Subnet {subnet_name} already exists in VPC {vpc_name}")
            return False
        
        # Validate subnet CIDR is within VPC CIDR
        try:
            vpc_network = ipaddress.ip_network(vpc_data["cidr"])
            subnet_network = ipaddress.ip_network(subnet_cidr)
            if not subnet_network.subnet_of(vpc_network):
                Logger.error(f"Subnet {subnet_cidr} is not within VPC CIDR {vpc_data['cidr']}")
                return False
        except ValueError as e:
            Logger.error(f"Invalid subnet CIDR: {e}")
            return False
        
        ns_name = f"{vpc_name}-{subnet_name}"
        
        # FIX: Use unique veth names
        vpc_num = "".join(filter(str.isdigit, vpc_name)) or "1"
        subnet_short = subnet_name[:4]
        veth_host = f"veth{vpc_num}{subnet_short}"
        veth_ns = f"vns{vpc_num}{subnet_short}"

        # Cleanup
        try:
            self.run_cmd(f"ip netns delete {ns_name}", check=False, capture=False)
            Logger.log(f"Cleaned up existing namespace: {ns_name}")
            sleep(1)
        except:
            pass
        try:
            self.run_cmd(f"ip link delete {veth_host}", check=False, capture=False)
            Logger.log(f"Cleaned up existing veth interface: {veth_host}")
        except:
            pass
        
        # Create network namespace
        self.run_cmd(f"ip netns add {ns_name}")
        Logger.log(f"Created namespace: {ns_name}")
        
        # Create veth pair
        self.run_cmd(f"ip link add {veth_host} type veth peer name {veth_ns}")
        Logger.log(f"Created veth pair: {veth_host} <-> {veth_ns}")
        
        # Move one end to namespace
        self.run_cmd(f"ip link set {veth_ns} netns {ns_name}")
        
        # Attach host end to bridge
        self.run_cmd(f"ip link set {veth_host} master {vpc_data['bridge']}")
        self.run_cmd(f"ip link set {veth_host} up")
        
        # CRITICAL FIX: Calculate IPs correctly
        subnet_hosts = list(subnet_network.hosts())
        subnet_gateway = str(subnet_hosts[0])  # First usable IP (10.0.1.1)
        subnet_ip = str(subnet_hosts[1])       # Second usable IP (10.0.1.2)
        
        # CRITICAL FIX: Add subnet gateway to bridge
        self.run_cmd(f"ip addr add {subnet_gateway}/{subnet_network.prefixlen} dev {vpc_data['bridge']}")
        Logger.log(f"Added subnet gateway {subnet_gateway}/{subnet_network.prefixlen} to bridge")
        
        # Configure namespace interface
        self.run_cmd(f"ip netns exec {ns_name} ip addr add {subnet_ip}/{subnet_network.prefixlen} dev {veth_ns}")
        self.run_cmd(f"ip netns exec {ns_name} ip link set {veth_ns} up")
        self.run_cmd(f"ip netns exec {ns_name} ip link set lo up")
        
        # Add default route through subnet gateway
        self.run_cmd(f"ip netns exec {ns_name} ip route add default via {subnet_gateway}")

        # FIX: Configure DNS for the namespace
        self.run_cmd(f"mkdir -p /etc/netns/{ns_name}", check=False)
        self.run_cmd(f"echo 'nameserver 8.8.8.8' > /etc/netns/{ns_name}/resolv.conf", check=False)
        self.run_cmd(f"echo 'nameserver 1.1.1.1' >> /etc/netns/{ns_name}/resolv.conf", check=False)
        
        Logger.success(f"Configured namespace {ns_name} with IP {subnet_ip}")
        
        # Configure NAT for public subnets
        if subnet_type == "public":
            self.setup_nat(vpc_data, ns_name, subnet_cidr)
        
        # Save subnet info
        vpc_data["subnets"][subnet_name] = {
            "cidr": subnet_cidr,
            "type": subnet_type,
            "namespace": ns_name,
            "veth_host": veth_host,
            "veth_ns": veth_ns,
            "ip": subnet_ip,
            "gateway": subnet_gateway
        }
        self.save_vpc_state(vpc_name, vpc_data)
        
        Logger.success(f"Subnet {subnet_name} added to VPC {vpc_name}")
        return True


    def setup_nat(self, vpc_data, ns_name, subnet_cidr):
        """Setup NAT for public subnet while allowing inter-subnet communication"""
        Logger.log(f"Setting up NAT for public subnet {subnet_cidr}")
        
        # Enable IP forwarding
        self.run_cmd("sysctl -w net.ipv4.ip_forward=1", capture=False)
        
        bridge = vpc_data["bridge"]
        iface = vpc_data["internet_interface"]
        
        # NAT only for this public subnet to internet
        self.run_cmd(
            f"iptables -t nat -A POSTROUTING -s {subnet_cidr} -o {iface} -j MASQUERADE",
            check=False
        )

        # Allow traffic FROM this subnet TO internet
        self.run_cmd(f"iptables -I FORWARD 1 -s {subnet_cidr} -i {bridge} -o {iface} -j ACCEPT", check=False)
        
        # Allow return traffic FROM internet TO this subnet
        self.run_cmd(f"iptables -I FORWARD 1 -d {subnet_cidr} -i {iface} -o {bridge} -m state --state RELATED,ESTABLISHED -j ACCEPT", check=False)
        
        # Allow communication within the same VPC (insert before DROP rules)
        self.run_cmd(f"iptables -I FORWARD 1 -i {bridge} -o {bridge} -j ACCEPT", check=False)

        Logger.success(f"NAT configured for {subnet_cidr}")
    
    def apply_firewall_rules(self, vpc_name, subnet_name, rules_file):
        """Apply firewall rules from JSON policy file"""
        Logger.log(f"Applying firewall rules to {vpc_name}/{subnet_name}")
        
        vpc_data = self.load_vpc_state(vpc_name)
        if not vpc_data or subnet_name not in vpc_data["subnets"]:
            Logger.error(f"Subnet {subnet_name} not found in VPC {vpc_name}")
            return False
        
        # Load rules
        with open(rules_file, 'r') as f:
            policy = json.load(f)
        
        ns_name = vpc_data["subnets"][subnet_name]["namespace"]
        
        # Apply ingress rules
        for rule in policy.get("ingress", []):
            port = rule["port"]
            protocol = rule["protocol"]
            action = rule["action"].upper()
            
            if action == "ALLOW":
                iptables_action = "ACCEPT"
            elif action == "DENY":
                iptables_action = "DROP"
            else:
                Logger.warning(f"Unknown action: {action}, skipping")
                continue
            
            cmd = (
                f"ip netns exec {ns_name} iptables -A INPUT "
                f"-p {protocol} --dport {port} -j {iptables_action}"
            )
            self.run_cmd(cmd, check=False)
            Logger.log(f"Applied rule: {protocol}/{port} -> {action}")
        
        Logger.success(f"Firewall rules applied to {subnet_name}")
        return True
    
    def peer_vpcs(self, vpc1_name, vpc2_name):
        """Create VPC peering connection with proper routing"""
        Logger.log(f"Creating peering between {vpc1_name} and {vpc2_name}")
        
        vpc1_data = self.load_vpc_state(vpc1_name)
        vpc2_data = self.load_vpc_state(vpc2_name)
        
        if not vpc1_data or not vpc2_data:
            return False
        
        # Check for CIDR overlap
        net1 = ipaddress.ip_network(vpc1_data["cidr"])
        net2 = ipaddress.ip_network(vpc2_data["cidr"])
        if net1.overlaps(net2):
            Logger.error(f"VPC CIDRs overlap: {vpc1_data['cidr']} and {vpc2_data['cidr']}")
            return False
        
        # Create veth pair for peering
        veth1 = f"peer-{vpc1_name}-{vpc2_name}"[:15]
        veth2 = f"peer-{vpc2_name}-{vpc1_name}"[:15]
        
        self.run_cmd(f"ip link add {veth1} type veth peer name {veth2}")
        
        # Attach to bridges
        self.run_cmd(f"ip link set {veth1} master {vpc1_data['bridge']}")
        self.run_cmd(f"ip link set {veth2} master {vpc2_data['bridge']}")
        self.run_cmd(f"ip link set {veth1} up")
        self.run_cmd(f"ip link set {veth2} up")
        
        # FIX: Allow cross-bridge communication for peered VPCs
        self.run_cmd(f"iptables -I FORWARD -i {vpc1_data['bridge']} -o {vpc2_data['bridge']} -j ACCEPT", check=False)
        self.run_cmd(f"iptables -I FORWARD -i {vpc2_data['bridge']} -o {vpc1_data['bridge']} -j ACCEPT", check=False)
        
        # Save peering info
        peering_info = {
            "peer_vpc": vpc2_name,
            "veth": veth1,
            "peer_cidr": vpc2_data["cidr"]
        }
        vpc1_data["peerings"].append(peering_info)
        self.save_vpc_state(vpc1_name, vpc1_data)
        
        peering_info = {
            "peer_vpc": vpc1_name,
            "veth": veth2,
            "peer_cidr": vpc1_data["cidr"]
        }
        vpc2_data["peerings"].append(peering_info)
        self.save_vpc_state(vpc2_name, vpc2_data)
        
        Logger.success(f"Peering established between {vpc1_name} and {vpc2_name}")
        return True
   
    def delete_vpc(self, vpc_name):
        """Delete a VPC and all its resources including isolation rules"""
        Logger.log(f"Deleting VPC: {vpc_name}")

        vpc_data = self.load_vpc_state(vpc_name)
        if not vpc_data:
            return False

        # Delete all subnets
        for subnet_name, subnet_info in vpc_data["subnets"].items():
            ns_name = subnet_info["namespace"]
            Logger.log(f"Deleting subnet {subnet_name} (namespace {ns_name})")
            
            # Delete namespace (this removes veth pair automatically)
            self.run_cmd(f"ip netns delete {ns_name}", check=False)
            
            # Remove host veth if it still exists
            self.run_cmd(f"ip link delete {subnet_info['veth_host']}", check=False)

        # Delete peering connections and remove cross-VPC rules
        for peering in vpc_data["peerings"]:
            Logger.log(f"Removing peering to {peering['peer_vpc']}")
            peer_data = self.load_vpc_state(peering["peer_vpc"])
            if peer_data:
                # Remove cross-bridge forwarding rules
                self.run_cmd(f"iptables -D FORWARD -i {vpc_data['bridge']} -o {peer_data['bridge']} -j ACCEPT", check=False)
                self.run_cmd(f"iptables -D FORWARD -i {peer_data['bridge']} -o {vpc_data['bridge']} -j ACCEPT", check=False)
            self.run_cmd(f"ip link delete {peering['veth']}", check=False)

        # Remove NAT rules
        self.run_cmd(
            f"iptables -t nat -D POSTROUTING -s {vpc_data['cidr']} "
            f"-o {vpc_data['internet_interface']} -j MASQUERADE",
            check=False
        )

        # FIX: Remove isolation rules
        self.run_cmd(f"iptables -D FORWARD -i {vpc_data['bridge']} -o {vpc_data['bridge']} -j ACCEPT", check=False)
        self.run_cmd(f"iptables -D FORWARD -i {vpc_data['bridge']} ! -o {vpc_data['bridge']} -j DROP", check=False)
        self.run_cmd(f"iptables -D FORWARD -o {vpc_data['bridge']} ! -i {vpc_data['bridge']} -j DROP", check=False)

        # Delete bridge
        self.run_cmd(f"ip link delete {vpc_data['bridge']}", check=False)

        # Delete state file
        self.delete_vpc_state(vpc_name)

        Logger.success(f"VPC {vpc_name} deleted successfully")
        return True
    
    def list_vpcs(self):
        """List all VPCs"""
        vpcs = []
        for filename in os.listdir(self.state_dir):
            if filename.endswith('.json'):
                vpc_name = filename[:-5]
                vpc_data = self.load_vpc_state(vpc_name)
                if vpc_data:
                    vpcs.append(vpc_data)
        return vpcs
    
    def show_vpc(self, vpc_name):
        """Show detailed VPC information"""
        vpc_data = self.load_vpc_state(vpc_name)
        if not vpc_data:
            return None
        
        print(f"\n{'='*60}")
        print(f"VPC: {vpc_data['name']}")
        print(f"{'='*60}")
        print(f"CIDR: {vpc_data['cidr']}")
        print(f"Bridge: {vpc_data['bridge']}")
        print(f"Gateway: {vpc_data['gateway']}")
        print(f"\nSubnets:")
        for name, info in vpc_data['subnets'].items():
            print(f"  - {name}:")
            print(f"      CIDR: {info['cidr']}")
            print(f"      Type: {info['type']}")
            print(f"      Namespace: {info['namespace']}")
            print(f"      IP: {info['ip']}")
        
        if vpc_data['peerings']:
            print(f"\nPeerings:")
            for peer in vpc_data['peerings']:
                print(f"  - {peer['peer_vpc']}")
        
        print(f"{'='*60}\n")
        return vpc_data

def main():
    parser = argparse.ArgumentParser(description="VPC Management CLI Tool")
    subparsers = parser.add_subparsers(dest='command', help='Available commands')
    
    # Create VPC
    create_parser = subparsers.add_parser('create', help='Create a new VPC')
    create_parser.add_argument('name', help='VPC name')
    create_parser.add_argument('cidr', help='CIDR block (e.g., 10.0.0.0/16)')
    create_parser.add_argument('--internet-interface', default='eth0', help='Internet interface')
    
    # Add subnet
    subnet_parser = subparsers.add_parser('add-subnet', help='Add subnet to VPC')
    subnet_parser.add_argument('vpc', help='VPC name')
    subnet_parser.add_argument('name', help='Subnet name')
    subnet_parser.add_argument('cidr', help='Subnet CIDR')
    subnet_parser.add_argument('--type', choices=['public', 'private'], default='private')
    
    # Apply firewall rules
    firewall_parser = subparsers.add_parser('apply-firewall', help='Apply firewall rules')
    firewall_parser.add_argument('vpc', help='VPC name')
    firewall_parser.add_argument('subnet', help='Subnet name')
    firewall_parser.add_argument('rules', help='Path to rules JSON file')
    
    # Peer VPCs
    peer_parser = subparsers.add_parser('peer', help='Create VPC peering')
    peer_parser.add_argument('vpc1', help='First VPC name')
    peer_parser.add_argument('vpc2', help='Second VPC name')
    
    # Delete VPC
    delete_parser = subparsers.add_parser('delete', help='Delete a VPC')
    delete_parser.add_argument('name', help='VPC name')
    
    # List VPCs
    list_parser = subparsers.add_parser('list', help='List all VPCs')
    
    # Show VPC
    show_parser = subparsers.add_parser('show', help='Show VPC details')
    show_parser.add_argument('name', help='VPC name')
    
    args = parser.parse_args()
    
    if not args.command:
        parser.print_help()
        sys.exit(1)
    
    # Check for root privileges
    if os.geteuid() != 0:
        Logger.error("This tool requires root privileges. Please run with sudo.")
        sys.exit(1)
    
    manager = VPCManager()
    
    try:
        if args.command == 'create':
            manager.create_vpc(args.name, args.cidr, args.internet_interface)
        elif args.command == 'add-subnet':
            manager.add_subnet(args.vpc, args.name, args.cidr, args.type)
        elif args.command == 'apply-firewall':
            manager.apply_firewall_rules(args.vpc, args.subnet, args.rules)
        elif args.command == 'peer':
            manager.peer_vpcs(args.vpc1, args.vpc2)
        elif args.command == 'delete':
            manager.delete_vpc(args.name)
        elif args.command == 'list':
            vpcs = manager.list_vpcs()
            if vpcs:
                print("\nAvailable VPCs:")
                for vpc in vpcs:
                    print(f"  - {vpc['name']} ({vpc['cidr']}) - {len(vpc['subnets'])} subnets")
            else:
                print("No VPCs found")
        elif args.command == 'show':
            manager.show_vpc(args.name)
    except Exception as e:
        Logger.error(f"Operation failed: {str(e)}")
        sys.exit(1)

if __name__ == "__main__":
    main()