import { X509Certificate } from "node:crypto";
import { Buffer } from "node:buffer";
import roots from "./apple-roots.json" with { type: "json" };

export function checkAppleCertificateRuntime() {
  const major = Number(process.versions.node.split(".")[0]);
  if (!Number.isInteger(major) || major < 22) {
    throw new Error("server_unavailable");
  }
  const certificate = new X509Certificate(Buffer.from(roots[1].der, "base64"));
  if (
    !certificate.raw.length ||
    !certificate.toString().startsWith("-----BEGIN CERTIFICATE-----") ||
    !certificate.verify(certificate.publicKey) ||
    !certificate.checkIssued(certificate) ||
    !certificate.publicKey.export({ type: "spki", format: "pem" })
  ) throw new Error("server_unavailable");
  void certificate.infoAccess;
  return {
    ready: true,
    environment: "Sandbox",
    node_major: major,
    certificate_runtime: true,
  };
}
