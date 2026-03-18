# EPM Rule Builder

## 📋 Description

A WPF GUI tool for building and managing **Endpoint Privilege Management (EPM)** elevation rules in Microsoft Intune. Uses the EPM Agent's EpmTools module to extract file metadata (hash, version, publisher, etc.) and connects to the Microsoft Graph API to create new EPM policies or add rules to existing ones.

---

## 🎯 Intent

Simplify the process of creating EPM elevation rules by providing a visual interface that:

- **Detects the EPM Agent** and uses `Get-FileAttributes` to gather file metadata automatically
- **Browses for EXE, MSI, or PS1 files** and displays their properties (file hash, version, publisher, description, internal name, etc.)
- **Connects to Microsoft Graph API** to manage Intune EPM policies directly
- **Supports all 5 elevation types**: User Confirmed, Automatic, Deny, Support Approved, and Elevate As Current User
- **Handles certificate-based signature validation** with multiple options:
  - Not Configured
  - Use certificate in reusable settings (pulls existing reusable settings from Intune)
  - Upload a certificate file (PEM format, Publisher or Certificate Authority type)
  - Upload and create as reusable setting
- **Configures argument restrictions** with `/`-prefixed argument validation
- **Manages child process behavior** (Allow, Deny, Allow by Rule)
- **Creates new EPM policies** or **adds rules to existing ones** with duplicate rule name validation

---

## ⚙️ Prerequisites

- **Run as Administrator** (`#Requires -RunAsAdministrator`)
- **Microsoft EPM Agent** installed (requires `EpmCmdlets.dll` from `C:\Program Files\Microsoft EPM Agent\EpmTools\`)
- **Microsoft.Graph.Authentication** PowerShell module for Graph API connectivity
- **Microsoft Graph API permissions**: `DeviceManagementConfiguration.ReadWrite.All`

---

## 📸 Screenshots

<!-- Add screenshots of the tool here -->
<!-- ![File Attributes Tab](../Pictures/EPMRuleBuilder_FileAttributes.png) -->
<!-- ![Intune Policy Tab](../Pictures/EPMRuleBuilder_IntunePolicy.png) -->

---

## 🚀 Usage

Run locally:

```powershell
.\Start-EPMRuleBuilder.ps1
```