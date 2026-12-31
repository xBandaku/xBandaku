$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$user = $env:GITHUB_REPOSITORY_OWNER
if (!$user) {
    $origin = git -C $root remote get-url origin 2>$null
    if ($LASTEXITCODE -ne 0 -or $origin -notmatch '^(?:https?://(?:[^/@]+@)?github\.com/|ssh://(?:git@)?github\.com(?::[0-9]+)?/|git@github\.com:)(?<owner>[a-z0-9-]+)/[^/\s]+/?$') {
        throw 'Could not detect the GitHub repository owner. Set GITHUB_REPOSITORY_OWNER or configure a GitHub origin remote.'
    }
    $user = $Matches.owner
}
if ($user -notmatch '^[a-z0-9-]+$') { throw 'Invalid GitHub repository owner.' }
$headers = @{ Accept = 'application/vnd.github+json'; 'User-Agent' = "$user-profile"; 'X-GitHub-Api-Version' = '2022-11-28' }
if ($env:GH_TOKEN) { $headers.Authorization = 'Bearer ' + $env:GH_TOKEN }
function Get-PublicData([string]$path) {
    $data = Invoke-RestMethod -Uri ('https://api.github.com/' + $path) -Headers $headers
    foreach ($item in $data) { Write-Output $item }
}
function Safe-Text([string]$text) {
    $text = [Net.WebUtility]::HtmlEncode(($text -replace '[\r\n]+', ' '))
    [regex]::Replace($text, '([\\`*_{}\[\]()#!|~])', '\$1')
}
function Count-Text([int]$count, [string]$noun) {
    if ($count -eq 1) { "$count $noun" } else { "$count ${noun}s" }
}
function Repo-Line($repo) {
    $line = '- [' + (Safe-Text $repo.full_name) + '](' + $repo.html_url + ')'
    if ($repo.description) { $line += ' — ' + (Safe-Text $repo.description) }
    $line
}
$query = [Uri]::EscapeDataString("author:$user is:pr is:public")
$mergedQuery = [Uri]::EscapeDataString("author:$user is:pr is:merged is:public")
$jobs = @{
    pulls = Start-ThreadJob -Name 'pulls' -ArgumentList $headers, $query -ScriptBlock {
        param($requestHeaders, $searchQuery)
        $selected = @()
        for ($page = 1; $page -le 10; $page++) {
            $response = Invoke-RestMethod -Uri ('https://api.github.com/search/issues?q=' + $searchQuery + "&sort=updated&order=desc&per_page=100&page=$page") -Headers $requestHeaders
            $batch = @($response.items)
            foreach ($pull in $batch) {
                $isProfileRefresh = $false
                if ($pull.repository_url -eq 'https://api.github.com/repos/xBandaku/xBandaku') {
                    $headBranch = $null
                    if ($pull.PSObject.Properties['head'] -and $pull.head) {
                        $headBranch = $pull.head.ref
                    }
                    $isProfileRefresh = ($pull.title -eq 'Refresh public GitHub activity') -or ($headBranch -eq 'profile-refresh')
                }
                if (!$isProfileRefresh) {
                    $selected += $pull
                    if ($selected.Count -ge 5) { break }
                }
            }
            if ($selected.Count -ge 5 -or $batch.Count -lt 100) { break }
        }
        [pscustomobject]@{ items = @($selected) }
    }
    contributions = Start-ThreadJob -Name 'contributions' -ArgumentList $headers, $mergedQuery -ScriptBlock {
        param($requestHeaders, $searchQuery)
        $items = @()
        for ($page = 1; $page -le 10; $page++) {
            $result = Invoke-RestMethod -Uri ('https://api.github.com/search/issues?q=' + $searchQuery + '&sort=updated&order=desc&per_page=100&page=' + $page) -Headers $requestHeaders
            $items += $result.items
            if ($items.Count -ge $result.total_count -or !$result.items.Count) { break }
        }
        $items
    }
    stars = Start-ThreadJob -Name 'stars' -ArgumentList $headers, $user -ScriptBlock {
        param($requestHeaders, $owner)
        $starredRepos = Invoke-RestMethod -Uri "https://api.github.com/users/$owner/starred?per_page=5&sort=created&direction=desc" -Headers $requestHeaders
        foreach ($repo in $starredRepos) { $repo }
    }
    extras = @(
        Start-ThreadJob -Name 'Deadlineem/Extras_Addon' -ArgumentList $headers -ScriptBlock {
            param($requestHeaders)
            Invoke-RestMethod -Uri 'https://api.github.com/repos/Deadlineem/Extras_Addon' -Headers $requestHeaders -ErrorAction Stop
        }
        Start-ThreadJob -Name 'Zenix-Al/f95-zone-highlighter' -ArgumentList $headers -ScriptBlock {
            param($requestHeaders)
            Invoke-RestMethod -Uri 'https://api.github.com/repos/Zenix-Al/f95-zone-highlighter' -Headers $requestHeaders -ErrorAction Stop
        }
    )
}
try {
    $repos = @()
    $page = 1
    do {
        $batch = @(Get-PublicData "users/$user/repos?type=owner&per_page=100&page=$page")
        $repos += $batch | Where-Object { !$_.private -and $_.name -ne $user }
        $page++
    } while ($batch.Count -eq 100)

    $requestJobs = @($jobs.pulls, $jobs.contributions, $jobs.stars) + @($jobs.extras)
    Wait-Job -Job $requestJobs | Out-Null
    foreach ($job in @($jobs.pulls, $jobs.contributions, $jobs.stars)) {
        if ($job.State -ne 'Completed') {
            throw "Failed to fetch $($job.Name) data: $($job.JobStateInfo.Reason)"
        }
    }
    $pulls = Receive-Job -Job $jobs.pulls
    $mergedPulls = @(Receive-Job -Job $jobs.contributions)
    $stars = @(Receive-Job -Job $jobs.stars)
    $contributedRepos = @(foreach ($job in $jobs.extras) {
        try {
            Receive-Job -Job $job -ErrorAction Stop
        } catch {
            Write-Warning "Could not fetch $($job.Name). Keeping its existing card. $($_.Exception.Message)"
        }
    })
}
finally {
    $requestJobs = @($jobs.pulls, $jobs.contributions, $jobs.stars) + @($jobs.extras)
    Remove-Job -Job $requestJobs -Force
}
$original = @($repos | Where-Object { !$_.fork } | Sort-Object created_at -Descending)
$contributionLines = $mergedPulls |
    Group-Object repository_url |
    ForEach-Object {
        $pull = $_.Group[0]
        $repoName = $pull.repository_url -replace '^https://api\.github\.com/repos/', ''
        $ownedRepo = $repos | Where-Object full_name -eq $repoName | Select-Object -First 1
        if ($repoName -and $repoName -ne "$user/$user" -and (!$ownedRepo -or $ownedRepo.fork)) {
            $repoUrl = 'https://github.com/' + $repoName
            '- [' + (Safe-Text $repoName) + '](' + $repoUrl + ') — [Merged PR: ' + (Safe-Text $pull.title) + '](' + $pull.html_url + ')'
        }
    }
$sections = @{
    projects = ($original | ForEach-Object { Repo-Line $_ }) -join "`n"
    contributed = $contributionLines -join "`n"
    prs = ($pulls.items | ForEach-Object {
        $repoName = ($_.repository_url -split '/repos/')[1]
        '- [' + (Safe-Text $_.title) + '](' + $_.html_url + ') on [' + (Safe-Text $repoName) + '](https://github.com/' + $repoName + ')'
    }) -join "`n"
    stars = ($stars | ForEach-Object { Repo-Line $_ }) -join "`n"
}
$readmePath = Join-Path $root 'README.md'
$readme = [IO.File]::ReadAllText($readmePath)
foreach ($key in $sections.Keys) {
    $pattern = '(?s)<!-- ' + $key + ':start -->.*?<!-- ' + $key + ':end -->'
    if (![regex]::IsMatch($readme, $pattern)) { throw "Missing README section: $key" }
    $replacement = "<!-- ${key}:start -->`n" + $sections[$key] + "`n<!-- ${key}:end -->"
    $readme = [regex]::Replace($readme, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $replacement })
}
$starCount = ($repos | Measure-Object stargazers_count -Sum).Sum
$languages = @($original | Where-Object language | Select-Object -ExpandProperty language -Unique | Sort-Object)
$languageLogos = @{
    'C#' = 'csharp'; 'C++' = 'cplusplus'; CSS = 'css3'; Go = 'go'; HTML = 'html5'
    Java = 'openjdk'; JavaScript = 'javascript'; Lua = 'lua'; PHP = 'php'; Python = 'python'
    Ruby = 'ruby'; Rust = 'rust'; TypeScript = 'typescript'
}
$languageBadges = $languages | ForEach-Object {
    $name = [string]$_
    # Shields splits badge paths on '-' and reads '_' as a space, so literal ones are doubled.
    $slug = [Uri]::EscapeDataString($name.Replace('-', '--').Replace('_', '__'))
    $logo = if ($languageLogos.ContainsKey($name)) { '&amp;logo=' + $languageLogos[$name] + '&amp;logoColor=white' } else { '' }
    '  <img alt="{0}" src="https://img.shields.io/badge/{1}-242424?style=for-the-badge{2}" />' -f ([Net.WebUtility]::HtmlEncode($name)), $slug, $logo
}
$languagePattern = '(?s)<!-- languages:start -->.*?<!-- languages:end -->'
if (![regex]::IsMatch($readme, $languagePattern)) { throw 'Missing README section: languages' }
$languageReplacement = "<!-- languages:start -->`n" + ($languageBadges -join "`n") + "`n<!-- languages:end -->"
$readme = [regex]::Replace($readme, $languagePattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $languageReplacement })
$values = @($repos.Count, $starCount, $original.Count, $languages.Count)
$labels = @('PUBLIC REPOS', 'REPO STARS', 'ORIGINAL PROJECTS', 'LANGUAGES')
$cards = for ($i = 0; $i -lt 4; $i++) {
    $x = 112.5 + 225 * $i
    '<text x="' + $x + '" y="53" fill="#f5f5f5" font-size="30" font-weight="700">' + $values[$i] + '</text>' +
    '<text x="' + $x + '" y="82" fill="#b5b5b5" font-size="11" letter-spacing="1.2">' + $labels[$i] + '</text>'
}
$svg = '<svg xmlns="http://www.w3.org/2000/svg" width="900" height="108" viewBox="0 0 900 108" role="img" aria-labelledby="title"><title id="title">Public project statistics for ' + $user + ', excluding the profile repository</title><rect width="900" height="108" rx="12" fill="#111111"/><path d="M225 24v60m225-60v60m225-60v60" stroke="#3d3d3d"/><g text-anchor="middle" font-family="Segoe UI,Arial,sans-serif">' + ($cards -join '') + '</g></svg>'

# Update locally hosted featured cards from the same public repository data.
$featured = @{
    'xBandaku/GLSS' = 'glss-stats'
    'xBandaku/GLQS' = 'glqs-stats'
    'Deadlineem/Extras_Addon' = 'extras-addon'
    'Zenix-Al/f95-zone-highlighter' = 'f95-zone-highlighter'
    'xBandaku/TwitchAdSolutions' = 'twitchadsolutions'
    'xBandaku/outpost-modbot' = 'outpost-modbot'
}
$projectCards = @{}
foreach ($name in $featured.Keys) {
    $repo = @($repos + $contributedRepos) | Where-Object full_name -eq $name | Select-Object -First 1
    if (!$repo) {
        Write-Warning "Repository missing from public data. Keeping the existing card for $name."
        continue
    }
    $language = if ($repo.language) { [string]$repo.language } else { 'Not specified' }
    $language = [Net.WebUtility]::HtmlEncode($language)
    $licenseName = if ($repo.license -and $repo.license.spdx_id -and $repo.license.spdx_id -ne 'NOASSERTION') {
        [string]$repo.license.spdx_id
    } else {
        'LICENSE NOT DETECTED'
    }
    $licenseName = [Net.WebUtility]::HtmlEncode($licenseName)
    $licenseWidth = [Math]::Min(128, [Math]::Max(60, ($licenseName.Length * 5.4) + 16))
    $licenseX = 352 - ($licenseWidth / 2)
    $licenseBadge = '<g id="license-badge"><rect x="' + $licenseX + '" y="132" width="' + $licenseWidth + '" height="18" rx="6" fill="#242424" stroke="#3d3d3d"/>' +
        '<text x="352" y="144" fill="#b5b5b5" font-size="9" font-weight="600">' + $licenseName + '</text></g>'
    $metadata = $licenseBadge + '<g id="repo-metadata">' +
        '<text x="64" y="145" fill="#b5b5b5" font-size="11">' + $language + '</text>' +
        '<text x="147" y="145" fill="#b5b5b5" font-size="11">★ ' + (Count-Text $repo.stargazers_count 'star') + '</text>' +
        '<text x="230" y="145" fill="#b5b5b5" font-size="11">⑂ ' + (Count-Text $repo.forks_count 'fork') + '</text></g>'
    $cardPath = Join-Path $root ('assets/projects/' + $featured[$name] + '.svg')
    $card = [IO.File]::ReadAllText($cardPath)
    $card = [regex]::Replace($card, 'height="(?:166|194)" viewBox="0 0 430 (?:166|194)"', 'height="166" viewBox="0 0 430 166"')
    $card = [regex]::Replace($card, '<rect x="1" y="1" width="428" height="(?:164|192)"', '<rect x="1" y="1" width="428" height="164"')
    $pattern = '(?:<g id="license-badge">.*?</g>)?<g id="repo-metadata">.*?</g>'
    if (![regex]::IsMatch($card, $pattern)) { throw "Missing metadata group in $cardPath" }
    $projectCards[$cardPath] = [regex]::Replace($card, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $metadata })
}


# Change image URLs when card contents change so GitHub does not reuse stale SVGs.
foreach ($name in $featured.Keys) {
    $relativeCard = 'assets/projects/' + $featured[$name] + '.svg'
    $cardPath = Join-Path $root $relativeCard
    if (!$projectCards.ContainsKey($cardPath)) { continue }
    $bytes = [Text.Encoding]::UTF8.GetBytes($projectCards[$cardPath])
    $digest = [Security.Cryptography.SHA256]::HashData($bytes)
    $version = [Convert]::ToHexString($digest).Substring(0, 12).ToLowerInvariant()
    $imagePattern = '(?<=src=")' + [regex]::Escape($relativeCard) + '(?:\?v=[^"]*)?(?=")'
    $versionedCard = $relativeCard + '?v=' + $version
    $readme = [regex]::Replace($readme, $imagePattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $versionedCard })
}

# Fetch everything before writing so an API failure preserves the last good profile.
[IO.File]::WriteAllText((Join-Path $root 'assets/stats.svg'), $svg + "`n")
[IO.File]::WriteAllText($readmePath, $readme)
foreach ($cardPath in $projectCards.Keys) {
    [IO.File]::WriteAllText($cardPath, $projectCards[$cardPath])
}
Write-Output 'Updated public projects, pull requests, stars, and repository statistics.'
