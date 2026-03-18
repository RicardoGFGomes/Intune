# Certificate to CSP

## 📋 Description

A GUI-based utility that converts certificate files (`.cer`, `.crt`, `.der`) to **CSP format** for Intune deployment. It extracts certificate details, generates the required OMA-URI path and Base64 encoding, and can deploy policies directly to Intune via the Microsoft Graph API.

---

## 🎯 Intent

Streamline the creation of custom Intune policies in CSP format for certificate deployment by providing a visual interface that:

- **Converts certificate files** (`.cer`, `.crt`, `.der`) to CSP-compatible format
- **Extracts certificate details** including subject, issuer, thumbprint, and validity dates
- **Generates OMA-URI paths** and Base64 encoding required for Intune custom configuration profiles
- **Creates new custom configuration policies** directly in Intune via Graph API
- **Adds certificates to existing policies** for consolidated certificate management
- **Supports manual export** of OMA-URI and Base64 values for use in other deployment tools

---

## ⚙️ Prerequisites

- **Microsoft.Graph.Authentication** PowerShell module for Graph API connectivity (optional, for direct Intune deployment)
- **Microsoft Graph API permissions** (for Intune integration):
  - `DeviceManagementConfiguration.ReadWrite.All` (Delegated)
  - `DeviceManagementServiceConfig.ReadWrite.All` (Delegated)
  - `Directory.Read.All` (Delegated)
- **Intune Administrator** or **Global Administrator** role (for policy deployment)

---

## 📸 Screenshots

<!-- Add screenshots of the tool here -->
<!-- ![Certificate Details](../Pictures/CertificatetoCSP_Details.png) -->
<!-- ![Intune Deployment](../Pictures/CertificatetoCSP_Deployment.png) -->

---

## 🚀 Usage

Run locally:

```powershell
.\Convert-CertificatetoCSP.ps1
```