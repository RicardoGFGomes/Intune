# Autopilot Registration GUID

## 📋 Description

A WPF GUI tool for managing **Windows Autopilot** device registrations. Displays device information, connects to the Microsoft Graph API, and streamlines the process of registering devices with the appropriate Autopilot profile assignments.

---

## 🎯 Intent

Simplify the Windows Autopilot device registration workflow by providing a visual interface that:

- **Displays device information** including IP address, serial number, and computer name
- **Checks internet connectivity** to ensure the device can reach required endpoints
- **Connects to Microsoft Graph API** for Autopilot profile management
- **Retrieves and manages Autopilot profiles** from Microsoft Intune
- **Extracts OrderID (Group Tags)** from dynamic group queries associated with profiles
- **Registers devices** with the selected Autopilot profile assignment

---

## ⚙️ Prerequisites

- **Run as Administrator** (`#Requires -RunAsAdministrator`)
- **Microsoft.Graph.Authentication** PowerShell module for Graph API connectivity
- **Internet connectivity** for Graph API communication
- **Microsoft Graph API permissions**: Appropriate Autopilot and device management permissions

---

## 📸 Screenshots

<!-- Add screenshots of the tool here -->
<!-- ![Device Information](../Pictures/AutopilotRegistrationGUID_DeviceInfo.png) -->
<!-- ![Profile Selection](../Pictures/AutopilotRegistrationGUID_Profiles.png) -->

---

## 🚀 Usage

Run locally:

```powershell
.\Start-AutopilotRegistrationGUID.ps1
```

Run directly from repository:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression (Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/RicardoGFGomes/Intune/refs/heads/main/Windows/Start-AutopilotRegistrationGUID.ps1' -UseBasicParsing).Content"
```
