#!/bin/bash
set -euo pipefail

# Load AWS credentials from .env
export $(grep -v '^#' .env | xargs)

AMI_ID="ami-0446b021dec428a7b"  # Amazon Linux 2023 x86_64
INSTANCE_TYPE="t2.nano"
KEY_NAME="test-proxy-key"
SG_NAME="test-proxy-sg"
TAG_NAME="test-proxy-1"

echo "==> Creating security group: $SG_NAME"
SG_ID=$(aws ec2 create-security-group \
  --group-name "$SG_NAME" \
  --description "Allow HTTP, HTTPS, SSH" \
  --query 'GroupId' --output text 2>/dev/null) || \
SG_ID=$(aws ec2 describe-security-groups \
  --group-names "$SG_NAME" \
  --query 'SecurityGroups[0].GroupId' --output text)

echo "    Security Group ID: $SG_ID"

# Add inbound rules (ignore errors if rules already exist)
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --protocol tcp --port 22 --cidr 0.0.0.0/0 2>/dev/null || true
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --protocol tcp --port 80 --cidr 0.0.0.0/0 2>/dev/null || true
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --protocol tcp --port 443 --cidr 0.0.0.0/0 2>/dev/null || true

echo "==> Creating key pair: $KEY_NAME"
aws ec2 create-key-pair \
  --key-name "$KEY_NAME" \
  --query 'KeyMaterial' --output text > "${KEY_NAME}.pem" 2>/dev/null || \
  echo "    Key pair already exists, using existing one"
chmod 400 "${KEY_NAME}.pem" 2>/dev/null || true

echo "==> Launching EC2 instance ($INSTANCE_TYPE)..."
INSTANCE_ID=$(aws ec2 run-instances \
  --image-id "$AMI_ID" \
  --instance-type "$INSTANCE_TYPE" \
  --key-name "$KEY_NAME" \
  --security-group-ids "$SG_ID" \
  --associate-public-ip-address \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$TAG_NAME}]" \
  --user-data '#!/bin/bash
yum install -y nginx
systemctl enable nginx
systemctl start nginx
cp /usr/share/nginx/html/index.html /usr/share/nginx/html/index.html.bak
' \
  --query 'Instances[0].InstanceId' --output text)

echo "    Instance ID: $INSTANCE_ID"

echo "==> Waiting for instance to be running..."
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"

PUBLIC_IP=$(aws ec2 describe-instances \
  --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)

echo ""
echo "=== EC2 Instance Ready ==="
echo "Instance ID:  $INSTANCE_ID"
echo "Public IP:    $PUBLIC_IP"
echo "SSH:          ssh -i ${KEY_NAME}.pem ec2-user@$PUBLIC_IP"
echo "Web:          http://$PUBLIC_IP"
echo ""
echo "Next steps:"
echo "  1. Add these GitHub Secrets to your repo:"
echo "     EC2_HOST     = $PUBLIC_IP"
echo "     EC2_USER     = ec2-user"
echo "     EC2_SSH_KEY  = (contents of ${KEY_NAME}.pem)"
echo "  2. Push to main to trigger deployment"
