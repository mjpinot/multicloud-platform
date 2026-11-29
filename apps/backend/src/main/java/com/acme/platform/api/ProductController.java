package com.acme.platform.api;

import io.opentelemetry.api.trace.Span;
import io.opentelemetry.api.trace.Tracer;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.UUID;

/**
 * Sample REST resource. Deliberately in-memory: the point of this repo is the
 * platform around the app, not business logic.
 *
 * Trace correlation: spanId/traceId are exposed on the response header
 * X-Trace-Id so support/SRE can pivot from a user complaint to a trace.
 */
@RestController
@RequestMapping("/api/v1/products")
public class ProductController {

    private final Tracer tracer = io.opentelemetry.api.GlobalOpenTelemetry.getTracer("platform-backend");

    public record Product(String id, String name, double price, String description) {}

    private static final List<Product> CATALOG = List.of(
        new Product("p-1", "Widget", 9.99, "A reliable widget"),
        new Product("p-2", "Gadget", 19.99, "A premium gadget")
    );

    @GetMapping
    public ResponseEntity<List<Product>> list(@RequestParam(defaultValue = "0") int page,
                                              @RequestParam(defaultValue = "20") int size) {
        var span = Span.current();
        span.setAttribute("app.page", page);
        return ResponseEntity.ok()
            .header("X-Trace-Id", span.getSpanContext().getTraceId())
            .body(CATALOG.stream().skip((long) page * size).limit(size).toList());
    }

    @GetMapping("/{id}")
    public ResponseEntity<Product> get(@PathVariable String id) {
        return CATALOG.stream()
            .filter(p -> p.id().equals(id))
            .findFirst()
            .<ResponseEntity<Product>>map(ResponseEntity::ok)
            .orElseGet(() -> ResponseEntity.notFound().build());
    }

    @PostMapping
    public ResponseEntity<Product> create(@RequestBody Product req) {
        // span.startSpan() would be explicit; the Spring Boot starter already
        // creates a server span per request — custom spans go here for fine-grained
        // work units (e.g. calls to GCP BigQuery for the ML tier).
        var created = new Product(UUID.randomUUID().toString(), req.name(), req.price(), req.description());
        return ResponseEntity.status(201).body(created);
    }
}
