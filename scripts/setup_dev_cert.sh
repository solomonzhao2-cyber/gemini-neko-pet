#!/usr/bin/env bash
# 一次性创建本机固定自签名代码签名证书（GeminiNekoPet Dev），导入当前用户登录钥匙串。
# 目的：解决 ad-hoc 签名每次重编译 cdhash 变化导致 macOS 辅助功能（BongoCat 敲键）与 Keychain（API Key）权限失效的问题。
set -euo pipefail

CERT_NAME="${NEKO_CODESIGN_IDENTITY:-GeminiNekoPet Dev}"
# WHY-NOT: 强制使用 macOS 自带 /usr/bin/openssl（LibreSSL），避免 Homebrew OpenSSL 3 默认 AES-256-CBC/PBKDF2 导出的 p12 被 security import 报 MAC verification failed 拒收。
OPENSSL_BIN="/usr/bin/openssl"
if [[ ! -x "$OPENSSL_BIN" ]]; then
  OPENSSL_BIN="openssl"
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
  echo "[setup_dev_cert] 本地有效代码签名证书 '$CERT_NAME' 已就绪，无需重复创建。"
  exit 0
fi

LOGIN_KEYCHAIN="$(security login-keychain | tr -d ' \"')"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 幂等保护：若之前导入过证书但中途取消了信任授权，直接导出并补设信任，避免重复 import 报 already exists 卡死
if security find-certificate -c "$CERT_NAME" -p "$LOGIN_KEYCHAIN" > "$TMP_DIR/existing.pem" 2>/dev/null && [[ -s "$TMP_DIR/existing.pem" ]]; then
  echo "[setup_dev_cert] 检测到钥匙串中已存在未信任证书 '$CERT_NAME'，跳过导入并补设代码签名信任..."
  security add-trusted-cert -r trustRoot -p codeSign -k "$LOGIN_KEYCHAIN" "$TMP_DIR/existing.pem"
else
  cat > "$TMP_DIR/cert.cnf" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = codesign_ext
prompt             = no

[ req_dn ]
CN = $CERT_NAME

[ codesign_ext ]
keyUsage         = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

  echo "[setup_dev_cert] 使用 $OPENSSL_BIN 生成本地自签名代码签名证书: $CERT_NAME ..."
  "$OPENSSL_BIN" req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" \
    -days 3650 \
    -config "$TMP_DIR/cert.cnf"

  "$OPENSSL_BIN" pkcs12 -export \
    -inkey "$TMP_DIR/key.pem" \
    -in "$TMP_DIR/cert.pem" \
    -out "$TMP_DIR/identity.p12" \
    -passout pass:neko-dev-local

  echo "[setup_dev_cert] 导入登录钥匙串 ($LOGIN_KEYCHAIN) 并允许 codesign 访问..."
  security import "$TMP_DIR/identity.p12" -k "$LOGIN_KEYCHAIN" -P neko-dev-local -T /usr/bin/codesign
  security add-trusted-cert -r trustRoot -p codeSign -k "$LOGIN_KEYCHAIN" "$TMP_DIR/cert.pem"
fi

echo "[setup_dev_cert] 提示：若在非交互终端执行 codesign 遇到 errSecInternalComponent，请在交互终端执行一次："
echo "  security set-key-partition-list -S apple-tool:,apple: -s -k \"<你的登录密码>\" \"$LOGIN_KEYCHAIN\""
echo "[setup_dev_cert] 当前有效签名身份："
security find-identity -v -p codesigning | grep -F "$CERT_NAME" || true
