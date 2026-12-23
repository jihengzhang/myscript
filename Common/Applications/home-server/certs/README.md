# Certificate note

`deploy.sh` creates a self-signed certificate with SANs for `www.bjmxai.com` and `192.168.0.114`. It enables TLS but is not publicly trusted. Replace `server.crt` and `server.key` with a trusted certificate/key pair after public DNS and the chosen ACME challenge are configured. Keep the private key mode 600 and never commit it.