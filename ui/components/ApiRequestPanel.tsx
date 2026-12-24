import React, { useState } from 'react';
import './ApiRequestPanel.css';

export interface ApiRequestPanelProps {
  endpoint: string;
  method?: 'GET' | 'POST' | 'PUT' | 'DELETE' | 'PATCH';
  requestBody?: Record<string, any> | string;
  response?: Record<string, any> | string;
  headers?: Record<string, string>;
  isLoading?: boolean;
  error?: string;
}

export const ApiRequestPanel: React.FC<ApiRequestPanelProps> = ({
  endpoint,
  method = 'POST',
  requestBody,
  response,
  headers = {},
  isLoading = false,
  error,
}) => {
  const [copiedSection, setCopiedSection] = useState<string | null>(null);
  const [isCurlExpanded, setIsCurlExpanded] = useState(false);

  const formatJson = (data: any): string => {
    if (typeof data === 'string') return data;
    return JSON.stringify(data, null, 2);
  };

  const REDACTED_VALUE = '[REDACTED]';
  const SENSITIVE_HEADER_PATTERN =
    /^(authorization|proxy-authorization|api[-_]?key|x[-_]?api[-_]?key|x[-_]?auth[-_]?token|access[-_]?token|secret[-_]?key)$/i;

  const isSensitiveHeader = (key: string): boolean => SENSITIVE_HEADER_PATTERN.test(key.trim());

  const sanitizeHeaders = (input: Record<string, string>): Record<string, string> => {
    const sanitized: Record<string, string> = {};
    Object.entries(input).forEach(([key, value]) => {
      sanitized[key] = isSensitiveHeader(key) ? REDACTED_VALUE : value;
    });
    return sanitized;
  };

  const generateCurl = (): string => {
    const headerFlags = Object.entries(sanitizeHeaders(headers))
      .map(([key, value]) => `-H "${key}: ${value}"`)
      .join(' \\\n  ');

    let curl = `curl -X ${method} \\\n  "${endpoint}"`;
    
    if (headerFlags) {
      curl += ` \\\n  ${headerFlags}`;
    }

    if (requestBody && (method === 'POST' || method === 'PUT' || method === 'PATCH')) {
      const body = formatJson(requestBody);
      curl += ` \\\n  -d '${body}'`;
    }

    return curl;
  };

  const copyToClipboard = async (text: string, section: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopiedSection(section);
      setTimeout(() => setCopiedSection(null), 2000);
    } catch (err) {
      console.error('Failed to copy:', err instanceof Error ? err.message : 'unknown error');
    }
  };

  const CopyButton: React.FC<{ text: string; section: string; label: string }> = ({
    text,
    section,
    label,
  }) => (
    <button
      type="button"
      className="copy-button"
      onClick={() => copyToClipboard(text, section)}
      title={`Copy ${section}`}
      aria-label={copiedSection === section ? `${label} copied` : `Copy ${label}`}
    >
      {copiedSection === section ? (
        <span className="copy-icon" aria-hidden="true">✓</span>
      ) : (
        <span className="copy-icon" aria-hidden="true">📋</span>
      )}
    </button>
  );

  return (
    <div className="api-request-panel">
      {/* Endpoint Section */}
      <div className="panel-section endpoint-section">
        <div className="section-header">
          <span className="method-badge" data-method={method}>
            {method}
          </span>
          <h3>Endpoint</h3>
        </div>
        <div className="section-content">
          <code className="endpoint-url">{endpoint}</code>
          <CopyButton text={endpoint} section="endpoint" label="endpoint URL" />
        </div>
      </div>

      {/* Request Body Section */}
      {requestBody && (
        <div className="panel-section request-section">
          <div className="section-header">
            <h3>Request Body</h3>
            <CopyButton text={formatJson(requestBody)} section="request" label="request body" />
          </div>
          <div className="section-content">
            <pre className="code-block">
              <code>{formatJson(requestBody)}</code>
            </pre>
          </div>
        </div>
      )}

      {/* Response Section */}
      <div className="panel-section response-section">
        <div className="section-header">
          <h3>Response</h3>
          {response && (
            <CopyButton text={formatJson(response)} section="response" label="response body" />
          )}
        </div>
        <div className="section-content">
          {isLoading ? (
            <div className="skeleton-loader">
              <div className="skeleton-line"></div>
              <div className="skeleton-line"></div>
              <div className="skeleton-line short"></div>
            </div>
          ) : error ? (
            <div className="error-message" role="alert">
              <span className="error-icon" aria-hidden="true" title="Error">
                ⚠️
              </span>
              <span>{error}</span>
            </div>
          ) : response ? (
            <pre className="code-block">
              <code>{formatJson(response)}</code>
            </pre>
          ) : (
            <div className="empty-state" role="status" aria-live="polite">
              No response yet
            </div>
          )}
        </div>
      </div>

      {/* cURL Command Section */}
      <div className="panel-section curl-section">
        <div className="section-header">
          <h3>cURL Command</h3>
          <button
            type="button"
            className="preview-toggle"
            onClick={() => setIsCurlExpanded((prev) => !prev)}
            aria-expanded={isCurlExpanded}
            aria-controls="curl-command-preview"
            aria-label={isCurlExpanded ? 'Collapse cURL command preview' : 'Expand cURL command preview'}
          >
            {isCurlExpanded ? 'Collapse' : 'Expand'}
          </button>
          <CopyButton text={generateCurl()} section="curl" label="cURL command" />
        </div>
        <div className="section-content">
          <pre
            id="curl-command-preview"
            className={`code-block curl-block${isCurlExpanded ? ' expanded' : ' collapsed'}`}
          >
            <code>{generateCurl()}</code>
          </pre>
        </div>
      </div>
    </div>
  );
};
