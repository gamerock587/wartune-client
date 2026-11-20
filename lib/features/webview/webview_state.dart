import 'package:flutter_riverpod/flutter_riverpod.dart';

enum WebViewStatus { idle, loading, loaded, error }

class WebViewState {
  const WebViewState({
    this.status = WebViewStatus.idle,
    this.url = '',
    this.progress = 0,
    this.errorMessage,
    this.canGoBack = false,
  });

  final WebViewStatus status;
  final String url;
  final int progress;
  final String? errorMessage;
  final bool canGoBack;

  WebViewState copyWith({
    WebViewStatus? status,
    String? url,
    int? progress,
    String? errorMessage,
    bool clearError = false,
    bool? canGoBack,
  }) {
    return WebViewState(
      status: status ?? this.status,
      url: url ?? this.url,
      progress: progress ?? this.progress,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      canGoBack: canGoBack ?? this.canGoBack,
    );
  }
}

class WebViewNotifier extends Notifier<WebViewState> {
  @override
  WebViewState build() => const WebViewState();

  void setLoading(String url) => state = WebViewState(
    status: WebViewStatus.loading,
    url: url,
    canGoBack: state.canGoBack,
  );

  void setLoaded(String url) => state = state.copyWith(
    status: WebViewStatus.loaded,
    url: url,
    clearError: true,
  );

  void setProgress(int p) => state = state.copyWith(progress: p);

  void setError(String message) => state = state.copyWith(
    status: WebViewStatus.error,
    errorMessage: message,
  );

  void setCanGoBack(bool v) => state = state.copyWith(canGoBack: v);
}

final webViewStateProvider = NotifierProvider<WebViewNotifier, WebViewState>(
  WebViewNotifier.new,
);
