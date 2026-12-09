# Single source of truth for the pinned Pester version (dev/CI only).
# Dot-sourced by restore.ps1 and test.ps1. Nothing here ships to user machines.
#
# Trust Verification: version and hash taken from the live PowerShell Gallery
# OData feed (Packages(Id='Pester',Version='6.3.0')) on 2026-12-09: 6.3.0 is the
# newest stable release (IsPrerelease=false, published 2026-12-05).
$PesterVersion = '6.3.0'
# Base64 SHA-512 of the .nupkg as reported by the gallery for that version.
$PesterPackageHash = 'VKAsEEY8Hru40W9YncnNuNA7MCEuLWu1tcWYobwOl1bV5F5qKXOnJ4bGef08x16zhrKibK6LlFh8ZWxpEvxYHg=='
