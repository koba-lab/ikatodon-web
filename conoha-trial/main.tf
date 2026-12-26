# お試し用。1 回の実行の中で作って消す（state はランナーの中だけに置く）。
terraform {
  required_version = "~> 1.16"

  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = "~> 3.6"
    }
  }
}

# 接続先と認証情報は環境変数 OS_* で渡す。
provider "openstack" {
  max_retries = 5
}

locals {
  name       = "ikatodon-trial"
  private_ip = "10.254.254.10"
}

variable "image_id" {
  type = string
}

variable "flavor_id" {
  type = string
}

variable "public_key" {
  type = string
}

# サーバーと、サーバーに関係するものを作るか。先にポートだけを試すために分けている。
variable "server" {
  type    = bool
  default = true
}

# プライベート網のポートをサーバーに付けるか。付けるにはサーバーの停止が要る。
variable "attach" {
  type    = bool
  default = false
}

variable "power_state" {
  type    = string
  default = "active"
}

# 本番のプライベート網には触らず、お試し専用の網を作る。
resource "openstack_networking_network_v2" "trial" {
  name = local.name
}

resource "openstack_networking_subnet_v2" "trial" {
  name        = local.name
  network_id  = openstack_networking_network_v2.trial.id
  cidr        = "10.254.254.0/24"
  enable_dhcp = false
  no_gateway  = true
}

resource "openstack_networking_port_v2" "trial" {
  name       = local.name
  network_id = openstack_networking_network_v2.trial.id

  fixed_ip {
    subnet_id  = openstack_networking_subnet_v2.trial.id
    ip_address = local.private_ip
  }
}

resource "openstack_networking_secgroup_v2" "trial" {
  count = var.server ? 1 : 0
  name  = local.name
}

resource "openstack_networking_secgroup_rule_v2" "ssh" {
  count             = var.server ? 1 : 0
  security_group_id = openstack_networking_secgroup_v2.trial[0].id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = "0.0.0.0/0"
}

resource "openstack_compute_keypair_v2" "trial" {
  count      = var.server ? 1 : 0
  name       = local.name
  public_key = var.public_key
}

resource "openstack_compute_instance_v2" "trial" {
  count           = var.server ? 1 : 0
  name            = local.name
  image_id        = var.image_id
  flavor_id       = var.flavor_id
  key_pair        = openstack_compute_keypair_v2.trial[0].name
  security_groups = ["default", openstack_networking_secgroup_v2.trial[0].name]
  power_state     = var.power_state
  user_data       = file("${path.module}/cloud-init.yaml")

  metadata = {
    instance_name_tag = local.name
  }

  depends_on = [openstack_networking_secgroup_rule_v2.ssh]

  # ConoHa はサーバー名を自分で付けるため、差分として扱わない。
  lifecycle {
    ignore_changes = [name]
  }
}

resource "openstack_compute_interface_attach_v2" "trial" {
  count       = var.server && var.attach ? 1 : 0
  instance_id = openstack_compute_instance_v2.trial[0].id
  port_id     = openstack_networking_port_v2.trial.id
}

output "server_ip" {
  value     = one(openstack_compute_instance_v2.trial[*].access_ip_v4)
  sensitive = true
}

output "port_ip" {
  value = one(openstack_networking_port_v2.trial.all_fixed_ips)
}

output "port_mac" {
  value     = openstack_networking_port_v2.trial.mac_address
  sensitive = true
}
