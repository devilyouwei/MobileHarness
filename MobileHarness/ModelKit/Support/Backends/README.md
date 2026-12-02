# Generic Native Inference Backends

CoreAI and CoreML compile as separate backends. Both expose graph execution to model adapters, which supply model-specific names, layouts and decoding.

## Purpose and ownership

Independent ModelKitCoreAI and ModelKitCoreML targets own reusable platform graph/tensor execution. Their interfaces carry native graph names, tensor values and execution results, with no model catalog, default selection or application policy. Concrete models own preprocessing, tokenizer/cache state, prompt formats and output decoding. Sharing an SDK does not create shared ownership of distinct models.

## Interfaces and data flow

Provider → native graph actor → public platform API → validated tensor result → provider. Providers own model resource leases and recurrent/session state. Graph actors isolate native objects and return explicit validation/native errors. CoreML prediction is synchronous within its actor; CoreAI execution awaits the native API and actor isolation alone is not an inference admission policy. Providers enforce resource leases and check cancellation around native work. Running kernels finish before their caller releases its lease; no waiting inference queue is introduced.

CoreAI wraps stateless named graph functions and tensors. CoreML wraps named floating-point tensor graphs. Model-specific native image execution is owned by YOLO; language execution by Gemma; FluidAudio speech integration by Nemotron/Kokoro; the MOSS graph pipeline by MossNano. Artifact transfer is documented in [Management](../Management/README.md).

Generic execution is separated from model-specific implementations.

[CoreAI](CoreAI/README.md) · [CoreML](#coreml) · [Parent design](../README.md)

<a id="coreml"></a>

## Core ML tensor graphs

Tensor graph input is bounded to 2,097,152 elements per feature. Output remains bounded to 1,048,576 elements per feature. The graph compiles raw Core ML packages on load and cleans up its temporary compiled copy.

[`CoreML/`](CoreML/)

[CoreMLGraph.swift](CoreML/CoreMLGraph.swift) owns actor-isolated loading and synchronous prediction for `ModelKitCoreML`. It validates input names, shape, count and finite values, copies multi-array outputs with their native shape and caps each output at 1,048,576 elements. Native Float16 values cross the Swift interface as Float. Providers choose function and compute units explicitly. Silero uses CPU-only and owns its recurrent state. Cancellation is checked around the native prediction, which the provider joins before releasing the lease.

CoreMLGraph accepts fixed, enumerated or ranged input shapes declared by Core ML, with positive dimensions and at most 1,048,576 elements per tensor. It allocates the requested validated shape; providers still validate model-specific output shapes.

Contiguous Float16/Float32 tensors use typed buffer transfers without per-element NSNumber allocation. Shape/stride checks select this path; strided views and other data types retain indexed conversion semantics. This optimization does not change shape, finiteness, cancellation or resource ownership contracts.
