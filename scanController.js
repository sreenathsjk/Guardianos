// backend/src/controllers/scanController.js
// Receives real device data from Flutter app → sends to Claude AI → returns analysis

const Anthropic = require('@anthropic-ai/sdk');
const { v4: uuidv4 } = require('uuid');
const { AppScore, Threat, User } = require('../models');

const anthropic = new Anthropic({
  apiKey: process.env.ANTHROPIC_API_KEY,
});

const scanController = {

  // ── Full device scan ─────────────────────────────────────────
  // Called automatically by Flutter app on startup + every 30 min
  async fullDeviceScan(req, res) {
    try {
      const { device, apps, scanTimestamp } = req.body;
      const userId = req.user.id;

      if (!apps || !Array.isArray(apps) || apps.length === 0) {
        return res.status(400).json({ error: 'No apps provided' });
      }

      // Build detailed prompt from REAL device data
      const deviceInfo = `
Device: ${device.brand} ${device.model}
Manufacturer: ${device.manufacturer}
Android Version: ${device.androidVersion} (SDK ${device.sdkVersion})
Security Patch: ${device.securityPatchLevel}
Build Type: ${device.buildType}
Is Rooted: ${device.isRooted}
Is Physical Device: ${device.isPhysicalDevice}
      `.trim();

      const appDetails = apps.map(app => `
- App: ${app.appName} (${app.packageName})
  Version: ${app.version}
  Installed: ${app.installedDaysAgo} days ago
  Permissions (${app.permissionCount}): ${app.permissions?.slice(0, 15).join(', ')}
  Has Camera: ${app.hasCameraPermission}
  Has Mic: ${app.hasMicPermission}  
  Has Location: ${app.hasLocationPermission}
  Has Contacts: ${app.hasContactsPermission}
  Has SMS: ${app.hasSMSPermission}
  Data Usage: ${app.dataUsageMB}MB/week
      `.trim()).join('\n\n');

      // Claude AI analysis with REAL data
      const message = await anthropic.messages.create({
        model: 'claude-sonnet-4-20250514',
        max_tokens: 4000,
        messages: [{
          role: 'user',
          content: `You are GuardianOS AI, an expert Android privacy and security analyst.

Analyze this REAL Android device and its installed apps. Provide accurate threat assessment.

═══ DEVICE PROFILE ═══
${deviceInfo}

═══ INSTALLED APPS (${apps.length} total) ═══
${appDetails}

Based on the actual permissions, package names, and behavior patterns of these REAL apps, provide a comprehensive security analysis.

Respond ONLY with valid JSON (no markdown, no backticks):

{
  "overallScore": <0-100 based on actual risk>,
  "riskLevel": "<CRITICAL|HIGH|MEDIUM|LOW|SAFE>",
  "aiSummary": "<2-3 sentence summary based on actual apps found>",
  "totalAppsScanned": ${apps.length},
  "criticalApps": <count>,
  "appScores": [
    {
      "appName": "<exact app name from list>",
      "packageName": "<exact package name>",
      "score": <0-100>,
      "riskLevel": "<critical|high|medium|low|safe>",
      "risks": ["<specific risk based on actual permissions>"],
      "aiVerdict": "<1 sentence specific to this app>"
    }
  ],
  "threats": [
    {
      "id": "<uuid>",
      "appName": "<app name>",
      "packageName": "<package>",
      "type": "<cameraSpy|micSpy|clipboardSteal|locationTrack|dataHarvest|spyware|stalkerware|adTracker>",
      "severity": "<critical|high|medium|low>",
      "description": "<specific threat description based on actual permissions>",
      "riskScore": <0.0-1.0>,
      "aiConfidence": <0.0-1.0>,
      "detectedAt": "${scanTimestamp || new Date().toISOString()}"
    }
  ],
  "rootingRisk": ${device.isRooted ? '"CRITICAL: Device is rooted"' : '"None detected"'},
  "androidVersionRisk": "<risk assessment for ${device.androidVersion}>",
  "permissionSummary": {
    "cameraApps": ["<apps with camera permission>"],
    "micApps": ["<apps with mic permission>"],
    "locationApps": ["<apps with location permission>"],
    "contactsApps": ["<apps with contacts permission>"]
  }
}`
        }]
      });

      const rawResponse = message.content[0].text;
      let analysisResult;

      try {
        let cleaned = rawResponse.trim()
          .replace(/```json\n?/g, '')
          .replace(/```\n?/g, '')
          .trim();
        analysisResult = JSON.parse(cleaned);
      } catch (parseErr) {
        console.error('Claude response parse error:', parseErr);
        return res.status(500).json({ error: 'AI analysis parsing failed' });
      }

      // Save app scores to database
      await _saveAppScores(analysisResult.appScores, userId);

      // Save detected threats
      await _saveThreats(analysisResult.threats, userId, device);

      // Emit real-time alerts for critical threats
      const io = req.app.get('io');
      const criticalThreats = (analysisResult.threats || [])
        .filter(t => t.severity === 'critical' || t.severity === 'high');

      for (const threat of criticalThreats) {
        io.to(`user:${userId}`).emit('threat:new', threat);
      }

      res.json(analysisResult);

    } catch (error) {
      console.error('Full scan error:', error);
      res.status(500).json({ error: 'Device scan failed: ' + error.message });
    }
  },

  // ── Single app scan ──────────────────────────────────────────
  // Called automatically when user installs a new app
  async scanSingleApp(req, res) {
    try {
      const { app, device } = req.body;
      const userId = req.user.id;

      const message = await anthropic.messages.create({
        model: 'claude-sonnet-4-20250514',
        max_tokens: 800,
        messages: [{
          role: 'user',
          content: `You are GuardianOS AI. Analyze this newly installed Android app.

App: ${app.appName}
Package: ${app.packageName}
Permissions: ${app.permissions?.join(', ')}
Has Camera: ${app.hasCameraPermission}
Has Mic: ${app.hasMicPermission}
Has Location: ${app.hasLocationPermission}
Has SMS: ${app.hasSMSPermission}
Has Contacts: ${app.hasContactsPermission}
Device: ${device.brand} ${device.model} Android ${device.androidVersion}

Return ONLY valid JSON:
{
  "appName": "${app.appName}",
  "packageName": "${app.packageName}",
  "score": <0-100>,
  "riskLevel": "<critical|high|medium|low|safe>",
  "risks": ["<specific risks based on actual permissions>"],
  "aiVerdict": "<specific verdict for this app>",
  "isThreat": <true|false>,
  "threatType": "<type if threat, null otherwise>",
  "threatSeverity": "<critical|high|medium|null>"
}`
        }]
      });

      let result;
      try {
        let cleaned = message.content[0].text.trim()
          .replace(/```json\n?/g, '').replace(/```\n?/g, '').trim();
        result = JSON.parse(cleaned);
      } catch (_) {
        return res.status(500).json({ error: 'Parse error' });
      }

      // Save to DB
      await AppScore.upsert({
        packageName: app.packageName,
        appName: app.appName,
        privacyScore: result.score,
        riskLevel: result.riskLevel,
        risks: result.risks,
        lastAnalyzed: new Date(),
      });

      res.json(result);

    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  },

  // ── Behavior event analysis ───────────────────────────────────
  // Called when background monitor detects suspicious behavior
  async analyzeBehavior(req, res) {
    try {
      const { packageName, eventType, eventData } = req.body;
      const userId = req.user.id;

      const message = await anthropic.messages.create({
        model: 'claude-sonnet-4-20250514',
        max_tokens: 500,
        messages: [{
          role: 'user',
          content: `GuardianOS AI threat detection. Analyze this behavior event:

App: ${packageName}
Event: ${eventType}
Data: ${JSON.stringify(eventData)}

Is this a privacy threat? Return ONLY JSON:
{
  "isThreat": <true|false>,
  "confidence": <0.0-1.0>,
  "threat": {
    "type": "<threat type or null>",
    "severity": "<critical|high|medium|low|null>",
    "description": "<specific description or null>"
  }
}`
        }]
      });

      let result;
      try {
        let cleaned = message.content[0].text.trim()
          .replace(/```json\n?/g, '').replace(/```\n?/g, '').trim();
        result = JSON.parse(cleaned);
      } catch (_) {
        return res.json({ isThreat: false });
      }

      if (result.isThreat && result.threat) {
        const threat = await Threat.create({
          id: uuidv4(),
          userId,
          packageName,
          appName: eventData.appName || packageName,
          threatType: result.threat.type || 'unknown',
          severity: result.threat.severity || 'medium',
          description: result.threat.description || '',
          riskScore: result.confidence,
          confidence: result.confidence,
          status: 'active',
        });

        // Real-time alert
        const io = req.app.get('io');
        io.to(`user:${userId}`).emit('threat:new', threat.toJSON());
      }

      res.json(result);

    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  },

  // ── Generate full privacy report ─────────────────────────────
  async generateReport(req, res) {
    try {
      const { appScores, device, threats } = req.body;

      const message = await anthropic.messages.create({
        model: 'claude-sonnet-4-20250514',
        max_tokens: 2000,
        messages: [{
          role: 'user',
          content: `GuardianOS AI — Generate a comprehensive privacy report.

Device: ${device.brand} ${device.model} (Android ${device.androidVersion})
Apps Analyzed: ${appScores.length}
Threats Found: ${threats.length}
Critical Apps: ${appScores.filter(a => a.riskLevel === 'critical').map(a => a.appName).join(', ')}
High Risk Apps: ${appScores.filter(a => a.riskLevel === 'high').map(a => a.appName).join(', ')}
Recent Threats: ${threats.slice(0,5).map(t => t.description).join('; ')}

Return ONLY valid JSON:
{
  "executiveSummary": "<3-4 sentences about actual apps and threats found>",
  "topRisks": ["<specific risk 1>", "<specific risk 2>", "<specific risk 3>"],
  "immediateActions": ["<action 1>", "<action 2>", "<action 3>"],
  "appRecommendations": "<specific recommendations based on actual apps>",
  "permissionAdvice": "<specific permission advice based on actual installed apps>",
  "overallVerdict": "<final verdict specific to this device>",
  "generatedAt": "${new Date().toISOString()}"
}`
        }]
      });

      let result;
      try {
        let cleaned = message.content[0].text.trim()
          .replace(/```json\n?/g, '').replace(/```\n?/g, '').trim();
        result = JSON.parse(cleaned);
      } catch (_) {
        return res.status(500).json({ error: 'Report generation failed' });
      }

      res.json(result);

    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  },
};

// ── Helper functions ─────────────────────────────────────────

async function _saveAppScores(appScores, userId) {
  if (!appScores) return;
  for (const score of appScores) {
    try {
      await AppScore.upsert({
        packageName: score.packageName,
        appName: score.appName,
        privacyScore: score.score,
        riskLevel: score.riskLevel,
        risks: score.risks || [],
        lastAnalyzed: new Date(),
      });
    } catch (_) {}
  }
}

async function _saveThreats(threats, userId, device) {
  if (!threats) return;
  for (const threat of threats) {
    try {
      await Threat.create({
        id: threat.id || uuidv4(),
        userId,
        appName: threat.appName,
        packageName: threat.packageName,
        threatType: threat.type || 'unknown',
        severity: threat.severity || 'medium',
        description: threat.description || '',
        riskScore: threat.riskScore || 0.5,
        confidence: threat.aiConfidence || 0.8,
        deviceId: `${device.brand}_${device.model}`.replace(/\s+/g, '_'),
        status: 'active',
        behaviorData: {},
      });
    } catch (_) {}
  }
}

module.exports = scanController;
