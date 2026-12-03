import 'package:material_ui/material_ui.dart';

Future<void> showReviewQuestions(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const ReviewQuestionsDialog(),
);

class ReviewQuestionsDialog extends StatelessWidget {
  const ReviewQuestionsDialog({super.key});

  static const questions = [
    (
      'Model components',
      'Which anatomical, physiological, and mechanistic components are represented in each model?',
    ),
    (
      'Coupling and feedback loops',
      'How are neural, muscular, body, sensory, and environmental components coupled, including to what extent closed feedback loops are implemented?',
    ),
    (
      'Parameter provenance',
      'Where do model parameters originate, and how are they experimentally measured, estimated, or assumed? How are fitted or machine-learning-derived values distinguished from measurements?',
    ),
    (
      'Calibration and validation',
      'What approaches are used for model calibration, empirical validation, and predictive evaluation, and to what extent are evaluation datasets independent of those used for parameter estimation?',
    ),
    (
      'Evolution of modeling approaches',
      'How have approaches evolved (linear/parallel) from neural and neuromechanical models to multiscale and closed-loop simulations?',
    ),
    (
      'Reproducibility',
      'How reproducible are the model specifications, code availability, parameter documentation, dataset accessibility, and workflows?',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Review questions'),
      scrollable: true,
      content: SizedBox(
        width: 680,
        child: SelectionArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Primary review question',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(
                          text:
                              'What computational approaches have been developed to construct biophysical models of ',
                        ),
                        const TextSpan(
                          text: 'C. elegans',
                          style: TextStyle(fontStyle: FontStyle.italic),
                        ),
                        const TextSpan(
                          text:
                              ', including closed-loop brain–body–environment simulations, and what biological realism and experimental validation have they achieved?',
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text('Secondary questions', style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              for (var i = 0; i < questions.length; i++) ...[
                Text(
                  '${i + 1}. ${questions[i].$1}',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(questions[i].$2),
                const SizedBox(height: 16),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
