# AL-Go: ympäristöjen täsmäytys ja julkaisu GitHubista

Ohje siitä, mitä kaikkea piti tehdä ennen kuin AL-Go for GitHub -putki saatiin
toimimaan päästä päähän: paikallinen kehitys → GitHub → CI/CD-build →
julkaisu Business Central -ympäristöön (`test_env`, `Production`).

Repo: `BusinessCentralMJM/AlGoProject1` (projektit `AlGoApp1`, `AlGoApp2`).

---

## 1. app.json:n täsmäytys kohdeympäristöön

Molemmissa AL-Go-projekteissa (`AlGoApp1/app.json`, `AlGoApp2/app.json`) oli
AL-Go-templaten oletusarvot, jotka eivät vastanneet oikeasti käytössä olevaa
BC-versiota (BC 28, sama tenant/ympäristö kuin muissa projekteissa).

Muutettiin:

```json
"platform": "28.0.0.0",
"application": "28.0.0.0",
...
"runtime": "17.0"
```

(vanhat arvot olivat `platform: 1.0.0.0`, `application: 22.0.0.0`, ei `runtime`-kenttää).

Tämä vaikuttaa kahteen asiaan:
- Paikallinen **symbolien lataus** (`AL: Download Symbols` VS Codessa) käyttää
  `.vscode/launch.json`:n tenant/environment-tietoja, mutta app.jsonin
  platform/application-versiot määrittävät mitä kääntäjä olettaa olevan käytettävissä.
- **GitHub Actionsin CI/CD** päättelee ladattavan BC-artifaktin version
  suoraan app.jsonin `application`-kentästä (koska `.AL-Go/settings.json`:ssa
  ei ole erikseen pinnattua `artifact`-asetusta) — paikallinen kehitys ja
  CI-build pysyvät näin samassa versiossa.

---

## 2. Muutosten vienti GitHubiin

`git push` epäonnistui aluksi 403-virheeseen, koska aktiivinen `gh`/Git-tili
oli väärä (`ext-mikkomakinen` eikä `makinenmikkoj`). Korjaus:

```powershell
gh auth switch --hostname github.com --user makinenmikkoj
```

Git Credential Manager käyttää `gh`:n kautta aktiivista tiliä, joten push
onnistui tämän jälkeen ilman muita muutoksia.

---

## 3. Julkaisu GitHubista BC-ympäristöön ("Publish To Environment")

Repossa on valmis workflow `.github/workflows/PublishToEnvironment.yaml`,
mutta sen käyttöönotto vaati useamman asetuksen kuntoon ennen kuin deploy
onnistui.

### 3.1 Kohdeympäristön pitää olla olemassa kahdessa eri paikassa

1. **Business Centralissa** itsessään (sandbox-ympäristö, esim. `test_env`)
   — luodaan admin centeristä tai `CreateOnlineDevelopmentEnvironment.yaml`-workflow'lla.
2. **GitHubin Environments-listassa** (repo → Settings → Environments →
   New environment → nimeksi täsmälleen sama, esim. `test_env`).

Jos GitHub-environmentia ei ole, workflow yrittää device-code-kirjautumista
automaattisesti — mutta jos environment ON olemassa GitHubissa, tätä
fallbackia ei enää käytetä, vaan `AUTHCONTEXT`-secret pitää olla valmiina
(katso kohta 3.3).

### 3.2 Device-code-kirjautuminen ei toiminut

`New-BcAuthContext -includeDeviceLogin` epäonnistui virheeseen
`AADSTS530035` ("sign-in onnistui, mutta ei oikeuksia"), sovelluksena
**Microsoft Azure PowerShell** (client id `1950a258-227b-4e31-a9cf-717495945fc2`).
Entra ID:n Sign-in logs näytti, ettei mikään Conditional Access -käytäntö
edes arvioinut pyyntöä (`Conditional access: Not applied`) — eli kyse ei
ollut tenantin omasta CA-säännöstä, vaan Microsoftin puolelta rajoitetusta
pääsystä juuri tälle julkiselle device-code-sovellukselle BC:n API:a vasten
(yleinen ilmiö laajalti käytetyn device-code-flow'n phishing-väärinkäytösten
vuoksi).

**Ratkaisu: ei käytetä device-loginia lainkaan, vaan oma Service-to-Service (S2S) -autentikointi.**

### 3.3 S2S-autentikoinnin pystytys

1. **Entra admin center** (`https://entra.microsoft.com`, kirjaudu sillä
   tilillä joka loi BC-trialin — se on kyseisen tenantin Global Admin) →
   **App registrations → New registration**
   - Nimi: esim. `AL-Go-CICD`
   - Supported account types: *Single tenant*
2. **Certificates & secrets → New client secret** → talteen heti (Value
   näkyy vain kerran).
3. **API permissions → Add a permission → Dynamics 365 Business Central →
   Application permissions** → `Automation.ReadWrite.All` → **Grant admin
   consent**.
4. **Business Centralin sisällä** (huom: eri paikka kuin BC Admin Center —
   tämä tehdään kirjautumalla itse BC-ympäristöön, esim. `test_env`):
   hae sivu **"Microsoft Entra Applications"** (vanha nimi *"Azure Active
   Directory Applications"*, BC:ssä uudelleennimetty Entra-rebrändäyksen
   myötä) → **Uusi** rivi:
   - Client ID = App registrationin **Application (client) ID** (Overview-sivulta,
     ei Secret Value eikä Secret ID)
   - State: Enabled
   - Permission set: `D365 FULL ACCESS` (viralliseen ohjeeseen suositellaan
     myös `D365 AUTOMATION` + `EXTEN. MGT. - ADMIN`)

   Tämä pitää tehdä **erikseen jokaisessa BC-ympäristössä** johon halutaan
   julkaista (esim. sekä `test_env`- että `development_env`-ympäristöissä),
   koska asetus ei periydy ympäristöjen välillä.

### 3.4 AUTHCONTEXT-secretin oikea muoto

Tärkein sudenkuoppa: `AUTHCONTEXT`-secretin arvon **ei pidä olla**
`New-BcAuthContext`-komennon PowerShell-olion JSON-dumppi (se aiheutti
oudon `deviceLoginTimeout` / `"Ticks" is a ReadOnly property` -virheen
Deploy-vaiheessa). AL-Go odottaa clientId/clientSecret-autentikoinnille
yksinkertaista, käsin kirjoitettua JSON-riviä:

```json
{"tenantId":"<tenantId>","scopes":"https://api.businesscentral.dynamics.com/","clientId":"<clientId>","clientSecret":"<clientSecret>"}
```

Tämä lisätään GitHubiin: repo → **Settings → Environments → <ympäristön nimi>
→ Environment secrets → New secret**:
- Name: `AUTHCONTEXT`
- Value: yllä oleva JSON, oikeat arvot sijoitettuna

(Vaihtoehtoisesti repo-tason secret nimellä `<environmentName>_AuthContext`,
jos halutaan eri credential per ympäristö ilman GitHub Environment -sidontaa.)

### 3.5 appVersion: "current" vs "latest"

`Publish To Environment` -workflow'n `appVersion`-syöte ei toiminut
odotetusti: `current` hakee aina **uusimman julkaistun GitHub Releasen**
(ei uusinta CI/CD-buildia!). Koska repossa oli vanha Release (`v1.0`),
`current` asensi vanhan, jo kuukausia sitten buildatun version — vaikka
CI/CD oli juuri ajanut onnistuneesti uusimman committin.

Kaksi vaihtoehtoa:

| Arvo | Mitä tekee |
|---|---|
| `current` | Uusin GitHub Release (ei-draft, ei-prerelease). Vaatii että Release on luotu `CreateRelease.yaml`-workflow'lla. |
| `latest` | Uusin onnistunut CI/CD-build-artefakti nykyiseltä branchilta — ei vaadi Releasea. **Tätä käytettiin testauksessa.** |

Testausvaiheessa `appVersion: latest` on nopein tapa saada tuorein koodi
ympäristöön ilman Release-hallintaa.

---

## 4. Toimiva prosessi jatkossa

1. Tee muutokset AL-koodiin / app.jsoniin paikallisesti.
2. `git add` + `git commit` + `git push origin main`
   (tarkista tarvittaessa aktiivinen `gh`-tili: `gh auth status`).
3. CI/CD-workflow käynnistyy automaattisesti pushista — odota vihreä ✓.
4. GitHub → **Actions → "Publish To Environment" → Run workflow**:
   - `appVersion`: `latest` (tai `current`, jos Release on ajan tasalla)
   - `environmentName`: kohdeympäristön nimi (esim. `test_env`)
   - `createEnvIfNotExists`: `false`
5. Deploy-job käyttää `AUTHCONTEXT`-secretiä automaattisesti, ei vaadi
   enää manuaalista kirjautumista.

## 5. Muistilista uutta ympäristöä varten

Kun lisätään julkaisu uuteen BC-ympäristöön (esim. myöhemmin `Production`
tai toinen sandbox), toista nämä:

- [ ] Ympäristö olemassa BC:ssä
- [ ] Sama-niminen GitHub Environment (Settings → Environments)
- [ ] Sama App registration (Client ID) lisätty BC:n **Microsoft Entra
      Applications** -sivulle *tässä nimenomaisessa ympäristössä*, State: Enabled
- [ ] `AUTHCONTEXT`-secret lisätty joko environment-tasolle tai
      `<environmentName>_AuthContext`-nimellä repo-tasolle
