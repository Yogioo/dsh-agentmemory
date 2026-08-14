import { defineTool } from '@deepseek-ai/dsh-tools'
import z from '@deepseek-ai/schemastery'
import { readFileSync, existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

/**
 * dsh-agentmemory — agent-plane tools bridging dsh to the agentmemory
 * REST API (rohitg00/agentmemory, default http://localhost:3111).
 *
 * Config (all optional):
 *   baseUrl:   agentmemory REST base (default http://localhost:3111)
 *   apiKeyEnv: environment variable holding the Bearer secret
 *              (default AGENTMEMORY_SECRET)
 *   apiKey:    literal secret; takes precedence over apiKeyEnv when set
 *   apiKeyFile: dotenv file to read the secret from when the env var is
 *              unset (default ~/.agentmemory/.env, agentmemory's own config)
 *   timeoutMs: per-request timeout (default 30000)
 *
 * Registered tools:
 *   memory_search   — semantic search over stored memories
 *   memory_remember — store a new memory
 *   memory_forget   — delete a memory by id or session
 *   memory_health   — agentmemory health/liveness check
 */

const name = 'dsh-agentmemory'
const inject = ['tools']

const Config = z.object({
  baseUrl: z.string().default('http://localhost:3111'),
  apiKeyEnv: z.string().default('AGENTMEMORY_SECRET'),
  apiKey: z.string().default(''),
  apiKeyFile: z.string().default(''),
  timeoutMs: z.number().default(30000),
})

function apply(ctx, config = {}) {
  const baseUrl = (config.baseUrl || 'http://localhost:3111').replace(/\/+$/, '')
  const apiKeyEnv = config.apiKeyEnv || 'AGENTMEMORY_SECRET'
  const timeoutMs = config.timeoutMs || 30000
  const apiKeyFile = config.apiKeyFile || join(homedir(), '.agentmemory', '.env')

  function resolveSecret() {
    if (config.apiKey) return config.apiKey
    const env = process.env[apiKeyEnv]
    if (env) return env
    // Fallback: read agentmemory's own dotenv file (~/.agentmemory/.env),
    // so the plugin works without process-environment wiring too.
    try {
      if (existsSync(apiKeyFile)) {
        const raw = readFileSync(apiKeyFile, 'utf8')
        const match = raw.match(new RegExp(`^\\s*${apiKeyEnv}\\s*=\\s*(.+?)\\s*$`, 'm'))
        if (match) return match[1].replace(/^['"]|['"]$/g, '')
      }
    } catch {
      // fall through to the error below
    }
    throw new Error(`agentmemory: no API key configured (config.apiKey unset, env ${apiKeyEnv} empty, and ${apiKeyFile} not readable)`)
  }

  async function callApi(path, options = {}) {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(new Error(`agentmemory: request timed out after ${timeoutMs}ms`)), timeoutMs)
    try {
      const response = await fetch(`${baseUrl}${path}`, {
        method: options.method || 'GET',
        headers: {
          Authorization: `Bearer ${resolveSecret()}`,
          'Content-Type': 'application/json',
        },
        body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
        signal: options.signal ? AbortSignal.any([options.signal, controller.signal]) : controller.signal,
      })
      if (!response.ok) {
        const text = await response.text().catch(() => '')
        throw new Error(`agentmemory ${path} failed: HTTP ${response.status} ${text.slice(0, 500)}`)
      }
      return await response.json()
    } finally {
      clearTimeout(timer)
    }
  }

  ctx.tools.register(defineTool({
    name: 'memory_search',
    description: 'Search the persistent agentmemory store. Query is required; limit caps results (max 100). format controls the returned shape: full (default, includes content), compact (titles only), or narrative (title + narrative prose). Use this before relying on remembered facts about a project, the user, or past work.',
    parameters: {
      query: { type: 'string', required: true, description: 'The search query text (semantic + keyword search).' },
      limit: { type: 'integer', description: 'Maximum number of results. Defaults to 20.' },
      format: { type: 'string', enum: ['full', 'compact', 'narrative'], description: 'Result format: full, compact, or narrative. Defaults to full.' },
      project: { type: 'string', description: 'Optional project filter.' },
      cwd: { type: 'string', description: 'Optional working-directory filter.' },
    },
    output: {
      schema: { type: 'json' },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute(args, exec) {
      const body = { query: args.query }
      if (args.limit !== undefined) body.limit = args.limit
      if (args.format !== undefined) body.format = args.format
      if (args.project !== undefined) body.project = args.project
      if (args.cwd !== undefined) body.cwd = args.cwd
      return await callApi('/agentmemory/search', { method: 'POST', body, signal: exec.signal })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'memory_remember',
    description: 'Store a fact or insight into the persistent agentmemory store so future sessions can recall it. type is one of pattern, preference, architecture, bug, workflow, fact (default fact). concepts is an optional array of tags; files an optional array of related paths; ttlDays an optional expiry. Use for durable knowledge: user preferences, project architecture decisions, environment facts, debugging lessons.',
    parameters: {
      content: { type: 'string', required: true, description: 'The memory content to store (plain text, complete sentence).' },
      type: { type: 'string', enum: ['pattern', 'preference', 'architecture', 'bug', 'workflow', 'fact'], description: 'Memory type. Defaults to fact.' },
      concepts: { type: 'array', items: { type: 'string' }, description: 'Optional concept tags.' },
      files: { type: 'array', items: { type: 'string' }, description: 'Optional related file paths.' },
      ttlDays: { type: 'integer', description: 'Optional time-to-live in days after which the memory expires.' },
      project: { type: 'string', description: 'Optional project scope.' },
    },
    output: {
      schema: { type: 'json' },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute(args, exec) {
      const body = { content: args.content }
      if (args.type !== undefined) body.type = args.type
      if (args.concepts !== undefined) body.concepts = args.concepts
      if (args.files !== undefined) body.files = args.files
      if (args.ttlDays !== undefined) body.ttlDays = args.ttlDays
      if (args.project !== undefined) body.project = args.project
      return await callApi('/agentmemory/remember', { method: 'POST', body, signal: exec.signal })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'memory_forget',
    description: 'Delete memories from the agentmemory store. Provide memoryId to delete one memory, or sessionId to delete all memories recorded under a session. One of the two is required.',
    parameters: {
      memoryId: { type: 'string', description: 'The memory id to delete.' },
      sessionId: { type: 'string', description: 'The session id whose memories to delete.' },
    },
    output: {
      schema: { type: 'json' },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute(args, exec) {
      const body = {}
      if (args.memoryId !== undefined) body.memoryId = args.memoryId
      if (args.sessionId !== undefined) body.sessionId = args.sessionId
      if (body.memoryId === undefined && body.sessionId === undefined) {
        throw new Error('memory_forget: memoryId or sessionId is required')
      }
      return await callApi('/agentmemory/forget', { method: 'POST', body, signal: exec.signal })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'memory_health',
    description: 'Check whether the agentmemory service is reachable and healthy, and return basic status (version, engine connection, worker count, memory pressure notes). Use this when memory tools fail or behave unexpectedly.',
    parameters: {},
    output: {
      schema: { type: 'json' },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute(_args, exec) {
      const data = await callApi('/agentmemory/health', { signal: exec.signal })
      return {
        status: data.health?.status ?? data.status,
        version: data.version,
        engineVersion: data.health?.workers?.[0]?.version ?? data.version,
        workers: data.health?.workers?.length ?? 0,
        notes: data.health?.notes ?? [],
      }
    },
  }))
}

export { Config, apply, inject, name }
