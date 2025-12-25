/*
Technitium DNS Server
Copyright (C) 2025  Blocked Services App

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.

*/

using DnsServerCore.ApplicationCommon;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using TechnitiumLibrary;
using TechnitiumLibrary.Net;
using TechnitiumLibrary.Net.Dns;
using TechnitiumLibrary.Net.Dns.EDnsOptions;
using TechnitiumLibrary.Net.Dns.ResourceRecords;
using TechnitiumLibrary.Net.Http.Client;

namespace BlockedServices
{
    public sealed class App : IDnsApplication, IDnsRequestBlockingHandler
    {
        #region variables

        IDnsServer? _dnsServer;

        bool _enableBlocking;
        uint _blockingAnswerTtl;
        bool _blockAsNxDomain;
        List<DnsARecordData> _blockingARecords = new List<DnsARecordData>();
        List<DnsAAAARecordData> _blockingAAAARecords = new List<DnsAAAARecordData>();
        DnsSOARecordData? _soaRecord;
        DnsNSRecordData? _nsRecord;

        Uri _servicesJsonUrl = new Uri("https://adguardteam.github.io/HostlistsRegistry/assets/services.json");
        int _updateIntervalHours;
        int _updateIntervalMinutes;

        HashSet<string> _enabledServiceIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        Dictionary<string, ServiceDefinition> _allServices = new Dictionary<string, ServiceDefinition>(StringComparer.OrdinalIgnoreCase);
        HashSet<string> _blockedDomains = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, Regex> _blockedRegexPatterns = new Dictionary<string, Regex>();

        string _servicesJsonFilePath = "";
        DateTime _servicesJsonLastUpdatedOn;
        Timer? _updateTimer;
        const int UPDATE_TIMER_INTERVAL = 60000; // 1 minute

        #endregion

        #region IDisposable

        public void Dispose()
        {
            if (_updateTimer is not null)
            {
                _updateTimer.Dispose();
                _updateTimer = null;
            }
        }

        #endregion

        #region private

        private static string? GetParentZone(string domain)
        {
            int i = domain.IndexOf('.');
            if (i > -1)
                return domain.Substring(i + 1);

            return null;
        }

        private static bool IsDomainBlocked(HashSet<string> blockedDomains, string domain, out string? foundDomain)
        {
            do
            {
                if (blockedDomains.Contains(domain))
                {
                    foundDomain = domain;
                    return true;
                }

                domain = GetParentZone(domain)!;
            }
            while (domain is not null);

            foundDomain = null;
            return false;
        }

        private bool IsDomainBlockedByRegex(string domain, out string? matchingPattern)
        {
            foreach (KeyValuePair<string, Regex> pattern in _blockedRegexPatterns)
            {
                if (pattern.Value.IsMatch(domain))
                {
                    matchingPattern = pattern.Key;
                    return true;
                }
            }

            matchingPattern = null;
            return false;
        }

        private static string ParseAdGuardRule(string rule, out bool isRegex)
        {
            isRegex = false;

            // AdGuardHome rules format: ||domain^
            // This means: block domain and all its subdomains
            if (rule.StartsWith("||") && rule.EndsWith("^"))
            {
                string domain = rule.Substring(2, rule.Length - 3); // Remove || and ^
                return domain.ToLowerInvariant();
            }

            // Handle regex patterns (if any)
            if (rule.StartsWith("/") && rule.EndsWith("/"))
            {
                isRegex = true;
                return rule.Substring(1, rule.Length - 2); // Remove leading and trailing /
            }

            // Simple domain rule
            if (rule.StartsWith("||"))
            {
                string domain = rule.Substring(2);
                if (domain.EndsWith("^"))
                    domain = domain.Substring(0, domain.Length - 1);
                return domain.ToLowerInvariant();
            }

            // Plain domain
            return rule.ToLowerInvariant();
        }

        private void BuildBlockedDomainsList()
        {
            HashSet<string> blockedDomains = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            Dictionary<string, Regex> blockedRegexPatterns = new Dictionary<string, Regex>();

            foreach (string serviceId in _enabledServiceIds)
            {
                if (_allServices.TryGetValue(serviceId, out ServiceDefinition? service))
                {
                    foreach (string rule in service.Rules)
                    {
                        string parsedRule = ParseAdGuardRule(rule, out bool isRegex);

                        if (isRegex)
                        {
                            try
                            {
                                Regex regex = new Regex(parsedRule, RegexOptions.IgnoreCase | RegexOptions.Singleline | RegexOptions.Compiled);
                                blockedRegexPatterns[rule] = regex;
                            }
                            catch (Exception ex)
                            {
                                _dnsServer?.WriteLog("Blocked Services app failed to parse regex rule: " + rule + "\r\n" + ex.ToString());
                            }
                        }
                        else
                        {
                            if (!string.IsNullOrEmpty(parsedRule) && DnsClient.IsDomainNameValid(parsedRule))
                            {
                                blockedDomains.Add(parsedRule);
                            }
                        }
                    }
                }
            }

            _blockedDomains = blockedDomains;
            _blockedRegexPatterns = blockedRegexPatterns;

            _dnsServer?.WriteLog("Blocked Services app built blocking list: " + blockedDomains.Count + " domains, " + blockedRegexPatterns.Count + " regex patterns");
        }

        private async Task<bool> DownloadServicesJsonAsync()
        {
            try
            {
                _dnsServer?.WriteLog("Blocked Services app is downloading services.json from: " + _servicesJsonUrl.AbsoluteUri);

                HttpClientNetworkHandler handler = new HttpClientNetworkHandler();
                handler.Proxy = _dnsServer!.Proxy;
                handler.NetworkType = _dnsServer.PreferIPv6 ? HttpClientNetworkType.PreferIPv6 : HttpClientNetworkType.Default;
                handler.DnsClient = _dnsServer;

                using (HttpClient http = new HttpClient(handler))
                {
                    if (File.Exists(_servicesJsonFilePath))
                        http.DefaultRequestHeaders.IfModifiedSince = File.GetLastWriteTimeUtc(_servicesJsonFilePath);

                    HttpResponseMessage httpResponse = await http.GetAsync(_servicesJsonUrl);
                    switch (httpResponse.StatusCode)
                    {
                        case HttpStatusCode.OK:
                            string downloadFilePath = _servicesJsonFilePath + ".downloading";

                            using (FileStream fS = new FileStream(downloadFilePath, FileMode.Create, FileAccess.Write))
                            {
                                using (Stream httpStream = await httpResponse.Content.ReadAsStreamAsync())
                                {
                                    await httpStream.CopyToAsync(fS);
                                }
                            }

                            File.Move(downloadFilePath, _servicesJsonFilePath, true);

                            if (httpResponse.Content.Headers.LastModified is null)
                            {
                                _servicesJsonLastUpdatedOn = DateTime.UtcNow;
                            }
                            else
                            {
                                _servicesJsonLastUpdatedOn = httpResponse.Content.Headers.LastModified.Value.UtcDateTime;
                                File.SetLastWriteTimeUtc(_servicesJsonFilePath, _servicesJsonLastUpdatedOn);
                            }

                            _dnsServer?.WriteLog("Blocked Services app successfully downloaded services.json (" + WebUtilities.GetFormattedSize(new FileInfo(_servicesJsonFilePath).Length) + ")");
                            return true;

                        case HttpStatusCode.NotModified:
                            _dnsServer?.WriteLog("Blocked Services app services.json is up to date");
                            return false;

                        default:
                            throw new HttpRequestException((int)httpResponse.StatusCode + " " + httpResponse.ReasonPhrase);
                    }
                }
            }
            catch (Exception ex)
            {
                _dnsServer?.WriteLog("Blocked Services app failed to download services.json and will use previously downloaded file (if available): " + _servicesJsonUrl.AbsoluteUri + "\r\n" + ex.ToString());
                return false;
            }
        }

        private void LoadServicesJson()
        {
            try
            {
                if (!File.Exists(_servicesJsonFilePath))
                {
                    _dnsServer?.WriteLog("Blocked Services app services.json file not found: " + _servicesJsonFilePath);
                    return;
                }

                _dnsServer?.WriteLog("Blocked Services app is reading services.json from: " + _servicesJsonFilePath);

                string jsonContent = File.ReadAllText(_servicesJsonFilePath);
                using JsonDocument jsonDocument = JsonDocument.Parse(jsonContent);
                JsonElement root = jsonDocument.RootElement;

                Dictionary<string, ServiceDefinition> allServices = new Dictionary<string, ServiceDefinition>(StringComparer.OrdinalIgnoreCase);

                if (root.TryGetProperty("blocked_services", out JsonElement blockedServices))
                {
                    foreach (JsonElement service in blockedServices.EnumerateArray())
                    {
                        string? id = service.GetProperty("id").GetString();
                        if (string.IsNullOrEmpty(id))
                            continue;

                        string? name = service.GetProperty("name").GetString();
                        List<string> rules = new List<string>();

                        if (service.TryGetProperty("rules", out JsonElement rulesArray))
                        {
                            foreach (JsonElement rule in rulesArray.EnumerateArray())
                            {
                                string? ruleStr = rule.GetString();
                                if (!string.IsNullOrEmpty(ruleStr))
                                    rules.Add(ruleStr);
                            }
                        }

                        allServices[id] = new ServiceDefinition
                        {
                            Id = id,
                            Name = name ?? id,
                            Rules = rules
                        };
                    }
                }

                _allServices = allServices;
                _servicesJsonLastUpdatedOn = File.GetLastWriteTimeUtc(_servicesJsonFilePath);

                _dnsServer?.WriteLog("Blocked Services app loaded " + allServices.Count + " services from services.json");
            }
            catch (Exception ex)
            {
                _dnsServer?.WriteLog("Blocked Services app failed to read services.json: " + _servicesJsonFilePath + "\r\n" + ex.ToString());
            }
        }

        private async void UpdateTimerCallbackAsync(object? state)
        {
            try
            {
                if (DateTime.UtcNow > _servicesJsonLastUpdatedOn.AddHours(_updateIntervalHours).AddMinutes(_updateIntervalMinutes))
                {
                    if (await DownloadServicesJsonAsync())
                    {
                        LoadServicesJson();
                        BuildBlockedDomainsList();
                    }
                }
            }
            catch (Exception ex)
            {
                _dnsServer?.WriteLog(ex);
            }
        }

        #endregion

        #region public

        public Task InitializeAsync(IDnsServer dnsServer, string config)
        {
            _dnsServer = dnsServer;

            _servicesJsonFilePath = Path.Combine(_dnsServer.ApplicationFolder, "services.json");

            using JsonDocument jsonDocument = JsonDocument.Parse(config);
            JsonElement jsonConfig = jsonDocument.RootElement;

            _enableBlocking = jsonConfig.GetPropertyValue("enableBlocking", true);
            _blockingAnswerTtl = jsonConfig.GetPropertyValue("blockingAnswerTtl", 30u);
            _blockAsNxDomain = jsonConfig.GetPropertyValue("blockAsNxDomain", false);

            if (jsonConfig.TryGetProperty("blockingAddresses", out JsonElement jsonBlockingAddresses))
            {
                List<DnsARecordData> aRecords = new List<DnsARecordData>();
                List<DnsAAAARecordData> aaaaRecords = new List<DnsAAAARecordData>();

                foreach (JsonElement jsonAddress in jsonBlockingAddresses.EnumerateArray())
                {
                    string? strAddress = jsonAddress.GetString();
                    if (IPAddress.TryParse(strAddress, out IPAddress? address))
                    {
                        switch (address.AddressFamily)
                        {
                            case AddressFamily.InterNetwork:
                                aRecords.Add(new DnsARecordData(address));
                                break;

                            case AddressFamily.InterNetworkV6:
                                aaaaRecords.Add(new DnsAAAARecordData(address));
                                break;
                        }
                    }
                }

                _blockingARecords = aRecords.Count > 0 ? aRecords : [new DnsARecordData(IPAddress.Parse("0.0.0.0"))];
                _blockingAAAARecords = aaaaRecords.Count > 0 ? aaaaRecords : [new DnsAAAARecordData(IPAddress.Parse("::"))];
            }
            else
            {
                _blockingARecords = [new DnsARecordData(IPAddress.Parse("0.0.0.0"))];
                _blockingAAAARecords = [new DnsAAAARecordData(IPAddress.Parse("::"))];
            }

            _soaRecord = new DnsSOARecordData(_dnsServer.ServerDomain, _dnsServer.ResponsiblePerson.Address, 1, 14400, 3600, 604800, _blockingAnswerTtl);
            _nsRecord = new DnsNSRecordData(_dnsServer.ServerDomain);

            string servicesJsonUrlStr = jsonConfig.GetPropertyValue("servicesJsonUrl", "https://adguardteam.github.io/HostlistsRegistry/assets/services.json");
            _servicesJsonUrl = new Uri(servicesJsonUrlStr);

            _updateIntervalHours = jsonConfig.GetPropertyValue("updateIntervalHours", 24);
            _updateIntervalMinutes = jsonConfig.GetPropertyValue("updateIntervalMinutes", 0);

            _enabledServiceIds = new HashSet<string>(jsonConfig.ReadArrayAsSet("enabledServices"), StringComparer.OrdinalIgnoreCase);

            // If services are already loaded, rebuild the blocked domains list immediately
            if (_allServices.Count > 0)
            {
                BuildBlockedDomainsList();
            }

            // Load services.json
            ThreadPool.QueueUserWorkItem(async delegate (object? state)
            {
                try
                {
                    if (File.Exists(_servicesJsonFilePath))
                    {
                        _servicesJsonLastUpdatedOn = File.GetLastWriteTimeUtc(_servicesJsonFilePath);
                        LoadServicesJson();
                        BuildBlockedDomainsList();
                    }
                    else
                    {
                        if (await DownloadServicesJsonAsync())
                        {
                            LoadServicesJson();
                            BuildBlockedDomainsList();
                        }
                    }

                    if (_updateTimer is null)
                    {
                        _updateTimer = new Timer(UpdateTimerCallbackAsync, null, Timeout.Infinite, Timeout.Infinite);
                        _updateTimer.Change(UPDATE_TIMER_INTERVAL, UPDATE_TIMER_INTERVAL);
                    }
                }
                catch (Exception ex)
                {
                    _dnsServer?.WriteLog(ex);
                }
            });

            return Task.CompletedTask;
        }

        public Task<bool> IsAllowedAsync(DnsDatagram request, IPEndPoint remoteEP)
        {
            // This app doesn't provide allow list functionality
            return Task.FromResult(false);
        }

        public Task<DnsDatagram?> ProcessRequestAsync(DnsDatagram request, IPEndPoint remoteEP)
        {
            if (!_enableBlocking)
                return Task.FromResult<DnsDatagram?>(null);

            DnsQuestionRecord question = request.Question[0];
            string domain = question.Name.ToLowerInvariant();

            // Check if domain is blocked
            bool isBlocked = false;
            string? blockedDomain = null;
            string? blockedRegex = null;

            if (IsDomainBlocked(_blockedDomains, domain, out blockedDomain))
            {
                isBlocked = true;
            }
            else if (IsDomainBlockedByRegex(domain, out blockedRegex))
            {
                isBlocked = true;
            }

            if (!isBlocked)
                return Task.FromResult<DnsDatagram?>(null);

            // Domain is blocked - return blocking response
            DnsResponseCode rcode;
            IReadOnlyList<DnsResourceRecord>? answer = null;
            IReadOnlyList<DnsResourceRecord>? authority = null;
            EDnsOption[]? options = null;

            if (_blockAsNxDomain)
            {
                rcode = DnsResponseCode.NxDomain;

                if (blockedDomain is null)
                    blockedDomain = domain;

                string? parentDomain = GetParentZone(blockedDomain);
                if (parentDomain is null)
                    parentDomain = string.Empty;

                authority = [new DnsResourceRecord(parentDomain, DnsResourceRecordType.SOA, question.Class, _blockingAnswerTtl, _soaRecord!)];
            }
            else
            {
                rcode = DnsResponseCode.NoError;

                switch (question.Type)
                {
                    case DnsResourceRecordType.A:
                        {
                            List<DnsResourceRecord> rrList = new List<DnsResourceRecord>(_blockingARecords.Count);

                            foreach (DnsARecordData record in _blockingARecords)
                                rrList.Add(new DnsResourceRecord(domain, DnsResourceRecordType.A, question.Class, _blockingAnswerTtl, record));

                            answer = rrList;
                        }
                        break;

                    case DnsResourceRecordType.AAAA:
                        {
                            List<DnsResourceRecord> rrList = new List<DnsResourceRecord>(_blockingAAAARecords.Count);

                            foreach (DnsAAAARecordData record in _blockingAAAARecords)
                                rrList.Add(new DnsResourceRecord(domain, DnsResourceRecordType.AAAA, question.Class, _blockingAnswerTtl, record));

                            answer = rrList;
                        }
                        break;

                    case DnsResourceRecordType.NS:
                        if (blockedDomain is null)
                            blockedDomain = domain;

                        if (domain.Equals(blockedDomain, StringComparison.OrdinalIgnoreCase))
                            answer = [new DnsResourceRecord(blockedDomain, DnsResourceRecordType.NS, question.Class, _blockingAnswerTtl, _nsRecord!)];
                        else
                            authority = [new DnsResourceRecord(blockedDomain, DnsResourceRecordType.SOA, question.Class, _blockingAnswerTtl, _soaRecord!)];

                        break;

                    case DnsResourceRecordType.SOA:
                        if (blockedDomain is null)
                            blockedDomain = domain;

                        answer = [new DnsResourceRecord(blockedDomain, DnsResourceRecordType.SOA, question.Class, _blockingAnswerTtl, _soaRecord!)];
                        break;

                    default:
                        if (blockedDomain is null)
                            blockedDomain = domain;

                        authority = [new DnsResourceRecord(blockedDomain, DnsResourceRecordType.SOA, question.Class, _blockingAnswerTtl, _soaRecord!)];
                        break;
                }
            }

            return Task.FromResult<DnsDatagram?>(new DnsDatagram(request.Identifier, true, DnsOpcode.StandardQuery, false, false, request.RecursionDesired, false, false, false, rcode, request.Question, answer, authority, null, request.EDNS is null ? ushort.MinValue : _dnsServer!.UdpPayloadSize, EDnsHeaderFlags.None, options));
        }

        #endregion

        #region properties

        public string Description
        { get { return "Blocks domain names based on AdGuardHome blocked services. Supports enabling/disabling individual services from the AdGuard Hostlists Registry. Services are automatically updated from the registry."; } }

        #endregion

        #region classes

        class ServiceDefinition
        {
            public string Id { get; set; } = "";
            public string Name { get; set; } = "";
            public List<string> Rules { get; set; } = new List<string>();
        }

        #endregion
    }
}

