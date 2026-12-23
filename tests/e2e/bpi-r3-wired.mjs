export function checkWiredCertificate([, id, pin], cert) {
  if (!cert || cert.fingerprint256.replaceAll(":", "").toLowerCase() !== pin ||
      cert.subject !== "CN=OpenLepus Wired " + id || !cert.checkIP("10.42.0.1") ||
      Date.parse(cert.validFrom) !== Date.UTC(2020, 0, 1) ||
      Date.parse(cert.validTo) !== Date.UTC(2040, 0, 1) ||
      cert.subject !== cert.issuer || !cert.verify(cert.publicKey)) {
    throw new Error("wired certificate mismatch");
  }
}
