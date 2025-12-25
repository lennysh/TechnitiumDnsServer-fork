# Blocked Services App

A Technitium DNS Server app that blocks domain names based on AdGuardHome blocked services. This app downloads service definitions from the [AdGuard Hostlists Registry](https://adguardteam.github.io/HostlistsRegistry/assets/services.json) and allows you to enable/disable individual services for blocking.

## Features

- **Service-based blocking**: Block entire services (like YouTube, Facebook, TikTok) with a single toggle
- **Automatic updates**: Automatically downloads and updates service definitions from AdGuard's Hostlists Registry
- **Selective blocking**: Enable or disable individual services as needed
- **Subdomain support**: Blocks domains and all their subdomains (e.g., blocking `youtube.com` also blocks `www.youtube.com`, `m.youtube.com`, etc.)
- **Flexible blocking**: Choose between NXDOMAIN responses or custom blocking IP addresses

## Configuration

Edit the `dnsApp.config` file to configure the app:

```json
{
  "enableBlocking": true,
  "blockingAnswerTtl": 30,
  "blockAsNxDomain": false,
  "blockingAddresses": [
    "0.0.0.0",
    "::"
  ],
  "servicesJsonUrl": "https://adguardteam.github.io/HostlistsRegistry/assets/services.json",
  "updateIntervalHours": 24,
  "updateIntervalMinutes": 0,
  "enabledServices": [
    "4chan",
    "9gag",
    "youtube",
    "facebook",
    "tiktok"
  ]
}
```

### Configuration Options

- **enableBlocking**: Enable or disable the blocking functionality (default: `true`)
- **blockingAnswerTtl**: TTL value for blocked responses in seconds (default: `30`)
- **blockAsNxDomain**: If `true`, return NXDOMAIN responses instead of blocking IPs (default: `false`)
- **blockingAddresses**: List of IP addresses to return for blocked domains (default: `["0.0.0.0", "::"]`)
- **servicesJsonUrl**: URL to download services.json from (default: AdGuard Hostlists Registry)
- **updateIntervalHours**: Hours between automatic updates (default: `24`)
- **updateIntervalMinutes**: Additional minutes for update interval (default: `0`)
- **enabledServices**: Array of service IDs to block (see available services below)

## Available Services

The app supports all services from the AdGuard Hostlists Registry. Some popular service IDs include:

- **Social Networks**: `facebook`, `twitter`, `instagram`, `tiktok`, `linkedin`, `reddit`, `pinterest`, `snapchat`, `4chan`, `9gag`
- **Streaming**: `youtube`, `netflix`, `hulu`, `disneyplus`, `spotify`, `twitch`, `vimeo`
- **Gaming**: `steam`, `epicgames`, `xbox`, `playstation`, `nintendo`
- **Messaging**: `whatsapp`, `telegram`, `discord`, `slack`, `skype`
- **Shopping**: `amazon`, `ebay`, `etsy`, `aliexpress`
- **And many more...**

To see all available services, check the [AdGuard Hostlists Registry](https://adguardteam.github.io/HostlistsRegistry/assets/services.json) or look at the downloaded `services.json` file in the app folder after the first run.

## How It Works

1. **Initialization**: On first run, the app downloads `services.json` from the AdGuard Hostlists Registry
2. **Service Parsing**: The app parses service definitions and extracts domain blocking rules
3. **Rule Processing**: AdGuardHome rules (like `||youtube.com^`) are converted to domain matching patterns
4. **Domain Matching**: When a DNS query arrives, the app checks if the domain matches any enabled service's rules
5. **Blocking Response**: If a match is found, the app returns either:
   - An NXDOMAIN response (if `blockAsNxDomain` is `true`)
   - A response with the configured blocking IP addresses (if `blockAsNxDomain` is `false`)
6. **Auto-Updates**: The app periodically checks for updates to the services.json file

## Rule Format

The app supports AdGuardHome rule formats:
- `||domain.com^` - Blocks `domain.com` and all subdomains
- `||domain.com` - Blocks `domain.com` and all subdomains
- `/regex/` - Regex pattern matching (if supported)

## Installation

1. Copy the `BlockedServicesApp` folder to your Technitium DNS Server's `apps` directory
2. Build the app (if needed) or use the pre-built DLL
3. The app will appear in the DNS Server's Apps section
4. Configure the `dnsApp.config` file with your desired settings
5. Add service IDs to the `enabledServices` array to enable blocking for those services

## Notes

- The app works independently of the DNS server's built-in blocking feature
- Service definitions are cached locally in the app folder as `services.json`
- The app automatically handles subdomain blocking (blocking `example.com` also blocks `www.example.com`, `api.example.com`, etc.)
- Updates are checked periodically based on the configured interval
- If the download fails, the app will use the previously downloaded services.json file

## Troubleshooting

- **Services not blocking**: Check that the service ID is correct and in the `enabledServices` array
- **Updates not working**: Verify the `servicesJsonUrl` is accessible and check the DNS server logs
- **Too many false positives**: Review the service rules in `services.json` to see which domains are being blocked

## License

This app is free software licensed under the GNU General Public License v3.0.

