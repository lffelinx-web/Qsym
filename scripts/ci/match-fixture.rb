# Genera un almacén de fastlane match FICTICIO (formato v2) para probar en la CI pública, sin secretos,
# scripts/github/Export-QSymDistributionCertificate.ps1. El cifrado reproduce literalmente
# Match::Encryption::EncryptionV2 y MatchDataEncryption (fastlane/match/lib/match/encryption/encryption.rb).
#
# Uso: ruby scripts/ci/match-fixture.rb <directorio>
# Crea: AuthKey_FIXTURE001.p8 (clave EC ficticia), FIXPEM0001.cer/.p12 (clave en PEM, como «fastlane cert»),
#       FIXP120001.cer/.p12 (clave en PKCS#12 sin contraseña, como «match import») y expected-sha1-*.txt.
require "openssl"
require "base64"
require "securerandom"
require "fileutils"

dir = ARGV.fetch(0)
FileUtils.mkdir_p(dir)
team = "DQ8GKWMTSV"

def encrypt_v2(data, password)
  salt = SecureRandom.random_bytes(8)
  cipher = OpenSSL::Cipher.new("aes-256-gcm")
  cipher.encrypt
  key_iv = OpenSSL::KDF.pbkdf2_hmac(password, salt: salt, iterations: 10_000, length: 32 + 12 + 24, hash: "sha256")
  cipher.key = key_iv[0..31]
  cipher.iv = key_iv[32..43]
  cipher.auth_data = key_iv[44..-1]
  encrypted = cipher.update(data) + cipher.final
  Base64.encode64("match_encrypted_v2__" + salt + cipher.auth_tag + encrypted)
end

p8 = OpenSSL::PKey::EC.generate("prime256v1").private_to_pem
File.binwrite(File.join(dir, "AuthKey_FIXTURE001.p8"), p8)
password = OpenSSL::Digest::SHA256.hexdigest(p8) # = printf '%s' "$ASC_KEY_P8" | shasum -a 256

ca_key = OpenSSL::PKey::RSA.new(2048)
ca = OpenSSL::X509::Certificate.new
ca.version = 2; ca.serial = 1
ca.subject = ca.issuer = OpenSSL::X509::Name.parse("/CN=Apple Worldwide Developer Relations Certification Authority/OU=G3/O=Apple Inc./C=US")
ca.public_key = ca_key.public_key; ca.not_before = Time.now - 60; ca.not_after = Time.now + 400 * 86_400
ca.sign(ca_key, OpenSSL::Digest::SHA256.new)

{ "FIXPEM0001" => :pem, "FIXP120001" => :pkcs12 }.each_with_index do |(id, kind), i|
  key = OpenSSL::PKey::RSA.new(2048)
  cert = OpenSSL::X509::Certificate.new
  cert.version = 2; cert.serial = 100 + i
  name = OpenSSL::X509::Name.new
  name.add_entry("UID", team)
  name.add_entry("CN", "Apple Distribution: Zoë Ñúñez Ficticio (#{team})", OpenSSL::ASN1::UTF8STRING)
  name.add_entry("OU", team)
  name.add_entry("O", "Zoë Ñúñez Ficticio", OpenSSL::ASN1::UTF8STRING)
  name.add_entry("C", "MX")
  cert.subject = name; cert.issuer = ca.subject
  cert.public_key = key.public_key; cert.not_before = Time.now - 60; cert.not_after = Time.now + 365 * 86_400
  ef = OpenSSL::X509::ExtensionFactory.new(ca, cert)
  cert.add_extension(ef.create_extension("basicConstraints", "CA:FALSE", true))
  cert.add_extension(ef.create_extension("extendedKeyUsage", "codeSigning", false))
  cert.add_extension(OpenSSL::X509::Extension.new("1.2.840.113635.100.6.1.7", OpenSSL::ASN1::Null.new(nil).to_der, true))
  cert.sign(ca_key, OpenSSL::Digest::SHA256.new)
  key_data = kind == :pem ? key.to_pem : OpenSSL::PKCS12.create("", "fixture", key, cert).to_der
  File.write(File.join(dir, "#{id}.cer"), encrypt_v2(cert.to_der, password))
  File.write(File.join(dir, "#{id}.p12"), encrypt_v2(key_data, password))
  File.write(File.join(dir, "expected-sha1-#{id}.txt"), OpenSSL::Digest::SHA1.hexdigest(cert.to_der).upcase)
end
puts "Almacén match v2 ficticio en #{dir}"
