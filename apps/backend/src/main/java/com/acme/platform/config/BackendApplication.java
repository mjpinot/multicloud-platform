package com.acme.platform.config;

import io.opentelemetry.api.trace.Span;
import io.opentelemetry.api.trace.Tracer;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * Main application entry point and core configuration wiring.
 * Separated from the API layer so that tracing/metrics configuration is
 * clearly testable and doesn't bleed business concerns.
 */
@Configuration
public class BackendApplication {

    @Value("${spring.application.name}")
    private String appName;

    @Bean
    public Tracer tracer() {
        return io.opentelemetry.api.GlobalOpenTelemetry.getTracer(appName);
    }

    /**
     * Expose current trace ID for log correlation. MDC is populated by the
     * OTel Spring Boot starter; this accessor is used in error responses
     * so that a failed request can be traced back in Tempo.
     */
    @Bean("currentTraceIdSupplier")
    public java.util.function.Supplier<String> currentTraceId() {
        return () -> {
            Span span = Span.current();
            return span.getSpanContext().isValid()
                ? span.getSpanContext().getTraceId()
                : "no-trace";
        };
    }
}
